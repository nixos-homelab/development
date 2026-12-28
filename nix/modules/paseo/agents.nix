# The agent CLIs the daemon runs, and what each reads of `instructions` and `mcpServers`.
#
# Claude Code: the managed settings and the managed memory in /etc/claude-code, and the MCP servers in `mcpServers` of
# ~/.claude.json, merged at each start: /etc/claude-code/managed-mcp.json would shut out the `paseo` server Paseo gives
# its agents.
{ inputs, ... }:
{
  homelab.features.paseo =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      cfg = config.homelab.paseo;
      hllib = inputs.homelab-shared.lib;
      json = pkgs.formats.json { };
      stdio =
        s:
        {
          inherit (s) command;
        }
        // lib.optionalAttrs (s.args != [ ]) { inherit (s) args; }
        // lib.optionalAttrs (s.env != { }) { inherit (s) env; };
      servers = lib.mapAttrs (_: stdio) cfg.mcpServers;
      instructions = pkgs.writeText "paseo-instructions.md" cfg.instructions;
      # Files at their paths in the root of the image
      etcFiles =
        name: files:
        pkgs.runCommand "paseo-${name}-files" { } (
          lib.concatStrings (lib.mapAttrsToList (path: file: "install -Dm444 ${file} $out/${path}\n") files)
        );
      table = {
        claude-code = {
          title = "Claude Code";
          package = "claude-code";
          packageDescription = "The `claude` CLI. Unfree: allow it with `nixpkgs.config.allowUnfreePackages`.";
          credential = {
            variable = "CLAUDE_CODE_OAUTH_TOKEN";
            secret = "paseo-claude";
            description = "Claude Code token of the Paseo daemon (`claude setup-token`)";
          };
          options.managedSettings = lib.mkOption {
            description = ''
              Managed settings of Claude Code, `/etc/claude-code/managed-settings.json` in the image: hooks, permissions
              and the like for every agent, which Claude Code ranks above the settings of the user and of projects. The
              keys are those of [the settings of Claude Code](https://code.claude.com/docs/en/settings).
            '';
            inherit (json) type;
            default = { };
            example = lib.literalExpression ''
              {
                permissions.allow = [ "Bash(git status)" ];
              }
            '';
          };
          files =
            agent:
            lib.optionalAttrs (agent.managedSettings != { }) {
              "etc/claude-code/managed-settings.json" =
                json.generate "managed-settings.json" agent.managedSettings;
            }
            // lib.optionalAttrs (cfg.instructions != "") {
              "etc/claude-code/CLAUDE.md" = instructions;
            };
          # Claude Code rewrites the file while it runs, and none runs yet
          start = lib.optionalString (servers != { }) ''
            claude_json="$HOME/.claude.json"
            if [ -e "$claude_json" ]; then
              ${lib.getExe pkgs.jq} --slurpfile servers ${json.generate "paseo-mcp-servers.json" servers} \
                '.mcpServers = (.mcpServers // { }) + $servers[0]' "$claude_json" >"$claude_json.tmp"
            else
              ${lib.getExe pkgs.jq} '{ mcpServers: . }' ${json.generate "paseo-mcp-servers.json" servers} \
                >"$claude_json.tmp"
            fi
            ${pkgs.coreutils}/bin/chmod 600 "$claude_json.tmp"
            ${pkgs.coreutils}/bin/mv "$claude_json.tmp" "$claude_json"
          '';
        };
      };
      enabled = lib.filterAttrs (name: _: cfg.agents.${name}.enable) table;
      credentials = lib.mapAttrs (_: a: a.credential) (
        lib.filterAttrs (_: a: a.credential != null) enabled
      );
    in
    {
      options.homelab.paseo = {
        agents = lib.mapAttrs (
          _: a:
          {
            enable = lib.mkEnableOption "${a.title} in the image, for the daemon to run agents with";
            package = lib.mkPackageOption pkgs a.package { extraDescription = a.packageDescription; };
          }
          // a.options
        ) table;
        instructions = lib.mkOption {
          description = ''
            Instructions for every agent of the daemon, which each agent CLI gets where it reads instructions of the
            administrator: Claude Code in the managed memory, `/etc/claude-code/CLAUDE.md`.
          '';
          type = lib.types.lines;
          default = "";
          example = "Commit with git in ~/Workspace.";
        };
        mcpServers = lib.mkOption {
          description = ''
            MCP servers of the agents, by name, each a command the agent starts. Claude Code gets them in `mcpServers`
            of `~/.claude.json`, at each start, replacing servers of the same name, so those added with `claude mcp add`
            stay. Paseo adds its own server, `paseo`, to each
            agent itself.
          '';
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                command = lib.mkOption {
                  description = "The executable of the server.";
                  type = lib.types.str;
                };
                args = lib.mkOption {
                  description = "The arguments of the server.";
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                };
                env = lib.mkOption {
                  description = "Environment variables of the server.";
                  type = lib.types.attrsOf lib.types.str;
                  default = { };
                };
              };
            }
          );
          default = { };
          example = lib.literalExpression ''
            {
              nixos.command = lib.getExe pkgs.mcp-nixos;
            }
          '';
        };
      };
      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = !cfg.mcpServers ? paseo;
            message = "homelab.paseo.mcpServers.paseo has the name of the server Paseo gives its agents itself; rename the server";
          }
        ];
        homelab.paseo = {
          imageContents = lib.concatLists (
            lib.mapAttrsToList (
              name: a:
              let
                files = a.files cfg.agents.${name};
              in
              [ cfg.agents.${name}.package ] ++ lib.optional (files != { }) (etcFiles name files)
            ) enabled
          );
          startCommands = lib.concatStrings (lib.mapAttrsToList (_: a: a.start) enabled);
        };
        setup-secrets = lib.mkIf (credentials != { }) {
          sources = lib.mapAttrs' (
            _: c:
            lib.nameValuePair "PASEO_${c.variable}" (
              hllib.setup-secrets.kubeSecretSource pkgs {
                inherit (c) description;
                namespace = "paseo";
                name = c.secret;
                field = c.variable;
                # Typed in on a real machine
                test = "echo test-${c.variable}";
              }
            )
          ) credentials;
          # A Secret each: setup-secrets applies each destination as the whole Secret
          destinations = lib.mapAttrsToList (
            _: c:
            hllib.setup-secrets.kubeSecretDestination pkgs {
              logPrefix = "Paseo (${c.variable})";
              namespace = "paseo";
              name = c.secret;
              data.${c.variable} = "PASEO_${c.variable}";
              # The pod starts without the token and reads it only at start
              restart = [ "deployment/paseo" ];
            }
          ) credentials;
        };
        homelab.kubernetes.submodules.instances.paseo.args.container.env = lib.mapAttrs' (
          _: c:
          lib.nameValuePair c.variable {
            valueFrom.secretKeyRef = {
              name = c.secret;
              key = c.variable;
              optional = true;
            };
          }
        ) credentials;
      };
    };
}
