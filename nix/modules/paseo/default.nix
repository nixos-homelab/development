{ inputs, self, ... }:
{
  lib,
  pkgs,
  config,
  ...
}:
let
  ccfg = config.homelab.cluster;
  cfg = config.homelab.paseo;
  hllib = inputs.homelab-shared.lib;
  inherit (config.homelab.workloads.securityContext) runAsUser runAsGroup;
  home = "/home/paseo";
  # The default of the daemon: only the CLI in the pod connects here, everyone else comes through the relay
  listen = "127.0.0.1:6767";
  paseo = import ./package.nix { inherit inputs pkgs; };
  # Node's os.userInfo() and the shells of the agents look the user up by UID
  passwd = pkgs.runCommand "paseo-passwd" { } ''
    mkdir -p $out/etc
    echo 'paseo:x:${toString runAsUser}:${toString runAsGroup}::${home}:/bin/bash' >$out/etc/passwd
    echo 'paseo:x:${toString runAsGroup}:' >$out/etc/group
  '';
  settingsFile = (pkgs.formats.json { }).generate "paseo-settings.json" cfg.settings;
  mcpServersFile = (pkgs.formats.json { }).generate "paseo-mcp-servers.json" cfg.mcpServers;
  # Where Claude Code reads the settings of the administrator on Linux
  claudeSettings = pkgs.writeTextDir "etc/claude-code/managed-settings.json" (
    builtins.toJSON cfg.claudeSettings
  );
  # The usual command line tools, for the agents and the scripts of this module
  tools = with pkgs; [
    bashInteractive
    coreutils
    findutils
    diffutils
    gnugrep
    gnused
    gawk
    gnutar
    gzip
    xz
    zstd
    unzip
    less
    file
    which
    procps
    util-linux
    patch
    ripgrep
    fd
    tree
    curl
    jq
    git
    inotify-tools
  ];
  # The settings into config.json, over what the daemon wrote there, before it starts. Without settings it leaves the
  # file alone, so the daemon writes its defaults into a new one. With settings a new file holds them alone: of the
  # defaults the daemon writes, only the CORS origin https://app.paseo.sh has no fallback in its code, and it matters
  # only to browsers that reach the listen address, which is 127.0.0.1 in the pod
  start = pkgs.writeShellScriptBin "paseo-start" ''
    set -euo pipefail
    ${lib.concatStrings (
      lib.mapAttrsToList (name: source: ''
        ${pkgs.coreutils}/bin/mkdir -p "$HOME"/${lib.escapeShellArg (dirOf name)}
        ${pkgs.coreutils}/bin/ln -sfn ${source} "$HOME"/${lib.escapeShellArg name}
      '') cfg.homeFiles
    )}
    ${lib.optionalString (cfg.mcpServers != { }) ''
      # The servers of the configuration replace those of the same name, the others stay. Claude Code rewrites the
      # file while it runs, and none runs yet
      claude_json="$HOME/.claude.json"
      if [ -e "$claude_json" ]; then
        ${lib.getExe pkgs.jq} --slurpfile servers ${mcpServersFile} '.mcpServers = (.mcpServers // { }) + $servers[0]' \
          "$claude_json" >"$claude_json.tmp"
      else
        ${lib.getExe pkgs.jq} '{ mcpServers: . }' ${mcpServersFile} >"$claude_json.tmp"
      fi
      ${pkgs.coreutils}/bin/chmod 600 "$claude_json.tmp"
      ${pkgs.coreutils}/bin/mv "$claude_json.tmp" "$claude_json"
    ''}
    ${lib.optionalString (cfg.settings != { }) ''
      config="$PASEO_HOME/config.json"
      umask 077
      ${pkgs.coreutils}/bin/mkdir -p "$PASEO_HOME"
      if [ -e "$config" ]; then
        ${lib.getExe pkgs.jq} --slurpfile settings ${settingsFile} '. * $settings[0]' "$config" >"$config.tmp"
      else
        ${lib.getExe pkgs.jq} . ${settingsFile} >"$config.tmp"
      fi
      ${pkgs.coreutils}/bin/mv "$config.tmp" "$config"
    ''}
    exec ${lib.getExe cfg.package} daemon run
  '';
  image = pkgs.dockerTools.buildImage {
    name = "cluster.local/paseo";
    # buildImage copies what the packages hold into the root, and puts into /nix/store only the closure of the store
    # paths the files there refer to. A package nothing refers to would be in /bin alone, so a container that runs it
    # from its store path wouldn't find it: the list refers to every one
    copyToRoot =
      cfg.imageContents
      ++ cfg.imageSetupContents
      ++ [
        (pkgs.writeTextDir "etc/paseo/image-contents" (
          lib.concatMapStrings (p: "${p}\n") (cfg.imageContents ++ cfg.imageSetupContents)
        ))
      ];
    config.Env = lib.mapAttrsToList (name: value: "${name}=${value}") cfg.imageEnvironment;
    config.WorkingDir = home;
    config.Entrypoint = [ (lib.getExe start) ];
  };
  # The relay of the paseo-relay module, when the configuration has it
  relay = config.homelab.paseo-relay or { };
  # The web app of the paseo-web module, likewise. With the relay in the same configuration, its Gateway routes the
  # WebSocket path of the relay too: clients reach both at its hostname
  web = config.homelab.paseo-web or { };
  gatewayRelay = web.enable or false && relay.enable or false;
  passwordSecret = "paseo-secrets";
  # A Secret of its own: setup-secrets applies each destination as the whole Secret, so a second destination writing
  # another field into paseo-secrets would remove the password
  claudeSecret = "paseo-claude";
  # And one for the environmentSecrets, for the same reason
  envSecret = "paseo-env";
  # No port reaches the daemon from outside the pod, so the probes connect from inside it
  listening.exec.command = [
    "bash"
    "-c"
    "exec 3<>/dev/tcp/${lib.replaceStrings [ ":" ] [ "/" ] listen}"
  ];
in
{
  options.homelab.paseo = {
    enable = lib.mkEnableOption "a headless Paseo daemon for scheduled Claude Code agents";
    debug = lib.mkEnableOption "debug mode";
    package = lib.mkOption {
      description = "Paseo, the daemon and the CLI. The pod runs `paseo daemon run`.";
      type = lib.types.package;
      default = paseo;
      defaultText = lib.literalMD "Paseo 0.19.2, built from the `paseo` flake input";
    };
    claudePackage = lib.mkPackageOption pkgs "claude-code" {
      extraDescription = "The `claude` CLI the daemon launches Claude agents with. Unfree: allow it with `nixpkgs.config.allowUnfreePredicate`.";
    };
    extraPackages = lib.mkOption {
      description = ''
        More packages on the PATH of the daemon and its agents: tools the agents of schedules call. The image has
        Paseo, Claude Code and the usual command line tools already: bash, coreutils, findutils, diffutils, grep, sed,
        awk, tar, gzip, xz, zstd, unzip, less, file, which, procps, util-linux, patch, ripgrep, fd, tree, curl, jq,
        git, gh and inotify-tools.
      '';
      type = lib.types.listOf lib.types.package;
      default = [ ];
      example = lib.literalExpression "[ pkgs.python3 ]";
    };
    mcpServers = lib.mkOption {
      description = ''
        MCP servers of Claude Code in the pod, by name, in the form of `mcpServers` in `~/.claude.json`: they go there
        at each start, replacing servers of the same name, so the servers added with `claude mcp add` stay. Paseo
        adds its own tools to each agent itself.
      '';
      type = lib.types.attrsOf (pkgs.formats.json { }).type;
      default = { };
      example = lib.literalExpression ''
        {
          nixos.command = lib.getExe pkgs.mcp-nixos;
        }
      '';
    };
    claudeSettings = lib.mkOption {
      description = ''
        Managed settings of Claude Code in the pod, `/etc/claude-code/managed-settings.json` in the image: hooks,
        permissions and the like for every agent, which Claude Code ranks above the settings of the user and of
        projects. The keys are those of [the settings of Claude Code](https://code.claude.com/docs/en/settings).
      '';
      type = (pkgs.formats.json { }).type;
      default = { };
      example = lib.literalExpression ''
        {
          permissions.allow = [ "Bash(git status)" ];
        }
      '';
    };
    homeFiles = lib.mkOption {
      description = ''
        Files linked into the home directory at each start, by path relative to it: configuration of the tools of the
        agents, such as `.claude/CLAUDE.md` for Claude Code. The link replaces a file at that path.
      '';
      type = lib.types.attrsOf lib.types.path;
      default = { };
      example = lib.literalExpression ''
        {
          ".claude/CLAUDE.md" = pkgs.writeText "CLAUDE.md" "Commit with git in ~/Workspace.";
        }
      '';
    };
    imageContents = lib.mkOption {
      description = "What the image of the daemon holds, copied to its root. The modules of the daemon add to it.";
      type = lib.types.listOf lib.types.package;
      internal = true;
    };
    imageSetupContents = lib.mkOption {
      description = "What the image holds for containers that run from its own store only: left out of the paths of the image the Nix store volume gets.";
      type = lib.types.listOf lib.types.package;
      internal = true;
      default = [ ];
    };
    imageEnvironment = lib.mkOption {
      description = "Environment variables of the image, so of every container that runs it. The modules of the daemon add to it.";
      type = lib.types.attrsOf lib.types.str;
      internal = true;
    };
    home = lib.mkOption {
      description = "The home directory of the daemon, on its volume.";
      type = lib.types.str;
      internal = true;
      readOnly = true;
      default = home;
    };
    image = lib.mkOption {
      description = "The image of the daemon, as a container takes it: the containers of its pod beside the daemon run it too.";
      type = lib.types.str;
      internal = true;
      readOnly = true;
      default = "${image.buildArgs.name}:${image.imageTag}";
    };
    settings = lib.mkOption {
      description = ''
        Settings of the daemon, merged into `~/.paseo/config.json` on its volume at each start: these win, the keys
        the daemon or `paseo daemon config` wrote there stay. Empty for the defaults of Paseo. The keys are those of
        [the configuration of Paseo](https://paseo.sh/docs/configuration); the environment variables this module sets
        (listen address, password, relay) override the matching ones.
      '';
      type = (pkgs.formats.json { }).type;
      default = { };
      example = lib.literalExpression "{ features.dictation.enabled = false; }";
    };
    hostname = lib.mkOption {
      description = ''
        Hostname of the pod. The daemon reports it to clients as the name of the host, so a fixed one keeps the label
        when a rollout replaces the pod, whose name would otherwise be the hostname.
      '';
      type = lib.types.str;
      default = "paseo";
      example = "nas";
    };
    environmentSecrets = lib.mkOption {
      description = ''
        Environment variables of the daemon, which its agents inherit, by name: the `setup-secrets` source each value
        comes from. The source must exist in the configuration (`setup-secrets.sources`), from this module or another.
        setup-secrets writes them into the Secret `paseo-env` and restarts the daemon when they change.
      '';
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = {
        GHOSTFOLIO_TOKEN = "GHOSTFOLIO_TOKEN";
      };
    };
    allowEgress = lib.mkOption {
      description = ''
        Apps the pods of the daemon may reach besides the relay and the internet, by the names of their egress
        policies: services in the cluster its agents use, such as `ghostfolio`.
      '';
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "ghostfolio" ];
    };
    storage = lib.mkOption {
      description = "Size of the volume with the home directory of the daemon: the state of Paseo (`~/.paseo`) and of Claude Code (`~/.claude`), and the checkouts of the agents.";
      type = lib.types.str;
      default = "5Gi";
    };
    appBaseUrl = lib.mkOption {
      description = ''
        URL of the Paseo web app the pairing links of the daemon open (`<appBaseUrl>/#offer=...`). Null leaves it to
        Paseo: `app.baseUrl` of `~/.paseo/config.json`, else `https://app.paseo.sh`.
      '';
      type = lib.types.nullOr lib.types.str;
      default = if web.enable or false then "https://${web.hostname}" else null;
      defaultText = lib.literalExpression ''
        if config.homelab.paseo-web.enable then "https://''${config.homelab.paseo-web.hostname}" else null
      '';
      example = "https://paseo.example.org";
    };
    relay = {
      endpoint = lib.mkOption {
        description = "`host:port` of the relay the daemon connects to.";
        type = lib.types.str;
        default = "paseo-relay.paseo-relay:4000";
      };
      useTls = lib.mkOption {
        description = "Whether the daemon connects to `endpoint` over TLS.";
        type = lib.types.bool;
        default = false;
      };
      publicEndpoint = lib.mkOption {
        description = "`host:port` of the relay as clients reach it, put in the pairing links of the daemon. Required unless the `paseo-relay` and `paseo-web` modules run the relay and the Gateway in front of it in the same configuration.";
        type = lib.types.nullOr lib.types.str;
        default = if gatewayRelay then "${web.hostname}:443" else null;
        defaultText = lib.literalExpression ''
          if config.homelab.paseo-relay.enable && config.homelab.paseo-web.enable then
            "''${config.homelab.paseo-web.hostname}:443"
          else
            null
        '';
        example = "paseo.example.org:443";
      };
      publicUseTls = lib.mkOption {
        description = "Whether clients connect to `publicEndpoint` over TLS.";
        type = lib.types.bool;
        default = gatewayRelay || cfg.relay.useTls;
        defaultText = lib.literalExpression ''
          config.homelab.paseo-relay.enable && config.homelab.paseo-web.enable || config.homelab.paseo.relay.useTls
        '';
      };
    };
  };
  imports = [
    inputs.setup-secrets.nixosModules.default
  ]
  ++ self.lib.importsApply [
    ./git.nix
    ./nix.nix
    ./grafana-mcp.nix
    ./kubernetes.nix
    ./beads.nix
    ./logs.nix
    ./grafana.nix
    ./alerts.nix
  ];
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.relay.publicEndpoint != null;
        message = "Paseo puts the relay address clients reach in its pairing links. Set `homelab.paseo.relay.publicEndpoint`, or enable the relay and the Gateway in front of it with `homelab.paseo-relay.enable = true` and `homelab.paseo-web.enable = true`";
      }
    ];
    homelab.cluster.images = [ image ];
    homelab.paseo = {
      imageContents = [
        pkgs.dockerTools.usrBinEnv
        pkgs.cacert
        cfg.package
        cfg.claudePackage
        passwd
        start
      ]
      ++ tools
      ++ lib.optional (cfg.claudeSettings != { }) claudeSettings
      ++ cfg.extraPackages
      ++ lib.optionals cfg.debug ccfg.debugTools;
      imageEnvironment = {
        PATH = "/bin:/usr/bin";
        USER = "paseo";
        HOME = home;
        # Here too, so `paseo` in `kubectl exec` finds the daemon
        PASEO_HOME = "${home}/.paseo";
        PASEO_LISTEN = listen;
        SSL_CERT_FILE = "/etc/ssl/certs/ca-bundle.crt";
      };
    };
    setup-secrets = {
      sources.PASEO_PASSWORD = hllib.setup-secrets.kubeSecretSource pkgs {
        description = "Paseo daemon password";
        namespace = "paseo";
        name = passwordSecret;
        field = "PASSWORD";
        generate = "head -c 1024 /dev/urandom | tr -dc A-Za-z0-9 | head -c 64";
      };
      sources.PASEO_CLAUDE_CODE_OAUTH_TOKEN = hllib.setup-secrets.kubeSecretSource pkgs {
        description = "Claude Code token of the Paseo daemon (`claude setup-token`)";
        namespace = "paseo";
        name = claudeSecret;
        field = "CLAUDE_CODE_OAUTH_TOKEN";
        # Typed in on a real machine
        test = "echo test-claude-token";
      };
      destinations = [
        (hllib.setup-secrets.kubeSecretDestination pkgs {
          logPrefix = "Paseo (PASSWORD)";
          namespace = "paseo";
          name = passwordSecret;
          data.PASSWORD = "PASEO_PASSWORD";
        })
        (hllib.setup-secrets.kubeSecretDestination pkgs {
          logPrefix = "Paseo (CLAUDE_CODE_OAUTH_TOKEN)";
          namespace = "paseo";
          name = claudeSecret;
          data.CLAUDE_CODE_OAUTH_TOKEN = "PASEO_CLAUDE_CODE_OAUTH_TOKEN";
          # The pod starts without the token and reads it only at start
          restart = [ "deployment/paseo" ];
        })
      ]
      ++ lib.optional (cfg.environmentSecrets != { }) (
        hllib.setup-secrets.kubeSecretDestination pkgs {
          logPrefix = "Paseo (${lib.concatStringsSep ", " (lib.attrNames cfg.environmentSecrets)})";
          namespace = "paseo";
          name = envSecret;
          data = cfg.environmentSecrets;
          # Environment variables are read only at start
          restart = [ "deployment/paseo" ];
        }
      );
    };
    homelab.kubernetes.submodules.instances.paseo = {
      submodule = "workload";
      args = {
        # The relay, and the Anthropic API for the agents
        allowEgress = [
          "paseo-relay"
          "internet"
        ]
        ++ cfg.allowEgress;
        dataPath = home;
        container = {
          inherit (cfg) image;
          imagePullPolicy = "Never";
          env = lib.mapAttrs (name: _: {
            valueFrom.secretKeyRef = {
              name = envSecret;
              key = name;
              optional = true;
            };
          }) cfg.environmentSecrets
          // {
            PASEO_PASSWORD.valueFrom.secretKeyRef = {
              name = passwordSecret;
              key = "PASSWORD";
            };
            CLAUDE_CODE_OAUTH_TOKEN.valueFrom.secretKeyRef = {
              name = claudeSecret;
              key = "CLAUDE_CODE_OAUTH_TOKEN";
              optional = true;
            };
            PASEO_RELAY_ENABLED.value = "true";
            PASEO_RELAY_ENDPOINT.value = cfg.relay.endpoint;
            PASEO_RELAY_USE_TLS.value = lib.boolToString cfg.relay.useTls;
            PASEO_RELAY_PUBLIC_ENDPOINT.value = lib.mkIf (
              cfg.relay.publicEndpoint != null
            ) cfg.relay.publicEndpoint;
            PASEO_RELAY_PUBLIC_USE_TLS.value = lib.boolToString cfg.relay.publicUseTls;
            PASEO_APP_BASE_URL.value = lib.mkIf (cfg.appBaseUrl != null) cfg.appBaseUrl;
          };
          startupProbe = listening // {
            periodSeconds = 5;
            failureThreshold = 60;
          };
          livenessProbe = listening;
          volumeMounts."/tmp".name = "tmp";
        };
      };
      config.kubernetes.resources = {
        persistentVolumeClaims.paseo.spec.resources.requests.storage = lib.mkForce cfg.storage;
        deployments.paseo.spec.template.spec = {
          inherit (cfg) hostname;
          volumes.tmp.emptyDir = { };
        };
      };
    };
  };
}
