# Checkouts in the home directory of the daemon, and GitHub tokens for git and gh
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
      inherit (cfg) home;
      # One Secret for all tokens: setup-secrets applies a destination as the whole Secret
      tokenSecret = "paseo-github";
      # Mounted as files, so a new token reaches git without a restart
      tokenDir = "/run/secrets/github";
      tokens = lib.concatLists (
        lib.mapAttrsToList (
          owner: kinds:
          map (kind: rec {
            inherit owner kind;
            source = "PASEO_GITHUB_TOKEN_${
              lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] owner)
            }_${lib.toUpper kind}";
            key = "${kind}.${lib.toLower owner}";
            path = "${kind}/${lib.toLower owner}";
            value = "\${${source}:-}";
          }) (lib.unique kinds)
        ) cfg.git.tokens
      );
      # The read-only token of the owner, else the read-write one, else empty
      readToken =
        owner:
        lib.foldr (t: rest: "\${${t.source}:-${rest}}") "" (
          lib.filter (t: t.owner == owner) (lib.sortOn (t: if t.kind == "ro" then 0 else 1) tokens)
        );
      nixConfKey = "nix.conf";
      gitConfig = pkgs.writeTextDir "etc/gitconfig" (
        lib.generators.toGitINI (
          {
            url."https://github.com/".insteadOf = [
              "git@github.com:"
              "ssh://git@github.com/"
            ];
            # NFS leaves .nfs* files while an open file gets replaced, and the home volume may be NFS.
            core.excludesFile = pkgs.writeText "paseo-git-excludes" ".nfs*\n";
          }
          // lib.optionalAttrs (cfg.git.credentialHelper != null) {
            credential."https://github.com" = {
              helper = cfg.git.credentialHelper;
              useHttpPath = true;
            };
          }
          // lib.optionalAttrs (cfg.git.user.name != null || cfg.git.user.email != null) {
            user = lib.filterAttrs (_: v: v != null) cfg.git.user;
          }
        )
      );
      # Clones the repositories that are missing, fetches the others. A working tree stays as it is: no checkout, reset or
      # merge. A repository that fails is reported and skipped, so the daemon starts all the same
      checkouts = pkgs.writeShellApplication {
        name = "paseo-checkouts";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.git
        ];
        text = ''
          failed=0
          while IFS=$'\t' read -r repo path; do
            dir=$HOME/Workspace/$path
            if [[ -e $dir/.git ]]; then
              echo "Fetching $repo in $dir"
              timeout 600 git -C "$dir" fetch --all --quiet || { echo "Fetching $repo failed" >&2; failed=1; }
            elif [[ -e $dir && -n $(ls -A "$dir") ]]; then
              echo "$dir has files and is no git checkout, skipped" >&2
              failed=1
            else
              echo "Cloning $repo into $dir"
              mkdir -p "$(dirname "$dir")"
              timeout 600 git clone --quiet "https://github.com/$repo" "$dir" || {
                echo "Cloning $repo failed" >&2
                rm -rf "$dir"
                failed=1
              }
            fi
          done <${
            pkgs.writeText "paseo-repositories" (
              lib.concatMapStrings (r: "${r.repo}\t${r.path}\n") cfg.repositories
            )
          }
          if (( failed )); then
            echo "Not all checkouts are current, see above" >&2
          fi
        '';
      };
      tokenVolume = {
        name = "github-tokens";
        readOnly = true;
      };
    in
    {
      options.homelab.paseo = {
        repositories = lib.mkOption {
          description = ''
            GitHub repositories checked out in `~/Workspace` of the daemon. Before the daemon starts, a container clones
            those that are missing over HTTPS, with `git.credentialHelper`, and fetches the others. It never
            checks out, resets or merges: the working trees stay as the agents left them.
          '';
          type = lib.types.listOf (
            lib.types.submodule {
              options = {
                repo = lib.mkOption {
                  description = "The repository, `owner/name`.";
                  type = lib.types.strMatching "[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+";
                  example = "nixos-homelab/development";
                };
                path = lib.mkOption {
                  description = "Where it is checked out, relative to `~/Workspace`.";
                  type = lib.types.strMatching "[^/].*";
                  example = "homelab/development";
                };
              };
            }
          );
          default = [ ];
          example = [
            {
              repo = "nixos-homelab/development";
              path = "homelab/development";
            }
          ];
        };
        git = {
          tokens = lib.mkOption {
            description = ''
              Fine-grained GitHub tokens of the daemon per GitHub user or organization: a read-only one (`ro`), a
              read-write one (`rw`) or both. Each is the `setup-secrets` source `PASEO_GITHUB_TOKEN_<OWNER>_<RO|RW>` (upper
              case, `-` as `_`), typed in, and goes into the Secret `paseo-github`, mounted at
              `<tokenDirectory>/<ro|rw>/<owner>` (owner in lower case) for `credentialHelper` and `gh` to pick from. With
              `nix.enable`, Nix fetches `github:` inputs with the read-only token of the owner of the repository, else the
              read-write one, and with that of `defaultOwner` for every other repository on GitHub. Nix fetches `git+https:`
              and `git+ssh:` inputs on GitHub with git, over HTTPS with `credentialHelper`.
            '';
            type = lib.types.attrsOf (
              lib.types.nonEmptyListOf (
                lib.types.enum [
                  "ro"
                  "rw"
                ]
              )
            );
            default = { };
            example = {
              nixos-homelab = [
                "ro"
                "rw"
              ];
            };
          };
          defaultOwner = lib.mkOption {
            description = ''
              The owner in `tokens` whose token Nix uses for repositories on GitHub of owners without one: the read-only
              one, else the read-write one. Anonymous requests to GitHub have a low rate limit.
            '';
            type = lib.types.nullOr lib.types.str;
            default = if cfg.git.tokens == { } then null else lib.head (lib.attrNames cfg.git.tokens);
            defaultText = lib.literalMD "the first owner in `tokens`, by name";
          };
          tokenDirectory = lib.mkOption {
            description = "Where the pod has the tokens: `ro/<owner>` and `rw/<owner>`, a file each, owner in lower case.";
            type = lib.types.str;
            readOnly = true;
            default = tokenDir;
          };
          credentialHelper = lib.mkOption {
            description = ''
              The git credential helper for `https://github.com`, a command git runs with `get`, `store` or `erase`, and
              with the path of the repository (`useHttpPath`). It picks a token from `tokenDirectory`, for instance the
              read-write one where it can push, else the read-only one. The containers that clone and push use it too.
              Null leaves git without credentials.
            '';
            type = lib.types.nullOr lib.types.str;
            default = null;
            example = lib.literalExpression ''"''${agent-tools}/bin/git-credential-agent"'';
          };
          gh = lib.mkOption {
            description = "`gh` in the image, for instance a wrapper that sets `GH_TOKEN` from `tokenDirectory` for the repository it works on.";
            type = lib.types.package;
            default = pkgs.gh;
            defaultText = lib.literalExpression "pkgs.gh";
          };
          nixConfigFile = lib.mkOption {
            description = "The file with the `access-tokens` of Nix for the tokens, which `nix.conf` includes, or null without tokens.";
            type = lib.types.nullOr lib.types.str;
            internal = true;
            readOnly = true;
            default = if cfg.git.tokens == { } then null else "${tokenDir}/${nixConfKey}";
          };
          user = {
            name = lib.mkOption {
              description = "`user.name` of git in the pod, the author of the commits of the agents.";
              type = lib.types.nullOr lib.types.str;
              default = null;
            };
            email = lib.mkOption {
              description = "`user.email` of git in the pod.";
              type = lib.types.nullOr lib.types.str;
              default = null;
            };
          };
        };
      };
      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = cfg.git.defaultOwner == null || lib.hasAttr cfg.git.defaultOwner cfg.git.tokens;
            message = "homelab.paseo.git.defaultOwner is ${toString cfg.git.defaultOwner}, an owner without tokens in homelab.paseo.git.tokens";
          }
        ];
        homelab.paseo = {
          imageContents = [
            gitConfig
            cfg.git.gh
            checkouts
          ];
          imageEnvironment = {
            # git of nixpkgs reads the system config from the prefix of the package
            GIT_CONFIG_SYSTEM = "/etc/gitconfig";
            # Nobody answers a prompt in the pod
            GIT_TERMINAL_PROMPT = "0";
            GH_PROMPT_DISABLED = "1";
          };
        };
        setup-secrets = lib.mkIf (tokens != [ ]) {
          sources = lib.listToAttrs (
            map (
              t:
              lib.nameValuePair t.source (
                hllib.setup-secrets.kubeSecretSource pkgs {
                  description = "GitHub token of the Paseo daemon for ${t.owner}, ${
                    if t.kind == "ro" then "read-only" else "read-write"
                  }";
                  namespace = "paseo";
                  name = tokenSecret;
                  field = t.key;
                  # Typed in on a real machine
                  test = "echo test-github-token";
                }
              )
            ) tokens
          );
          # The tokens, and with Nix its configuration for them, derived here so it follows the tokens
          destinations = [
            (hllib.setup-secrets.clusterDestination pkgs {
              logPrefix = "Paseo (GitHub tokens)";
              # The TUI stores each token on its own, while the others may have no value yet
              wants = map (t: t.source) tokens;
              outputs = [ "kube:paseo/${tokenSecret}" ];
              script = ''
                fields=()
                ${lib.concatMapStrings (t: ''
                  [[ -z ${t.value} ]] || fields+=(${t.key} "${t.value}")
                '') tokens}
                if (( ''${#fields[@]} == 0 )); then
                  echo "No GitHub token has a value yet"
                  exit 0
                fi
                ${lib.optionalString cfg.nix.enable ''
                  access_tokens=()
                  ${lib.concatMapStrings (owner: ''
                    [[ -z ${readToken owner} ]] || access_tokens+=("github.com/${owner}=${readToken owner}")
                  '') (lib.attrNames cfg.git.tokens)}
                  ${lib.optionalString (cfg.git.defaultOwner != null) ''
                    [[ -z ${readToken cfg.git.defaultOwner} ]] ||
                      access_tokens=("github.com=${readToken cfg.git.defaultOwner}" "''${access_tokens[@]}")
                  ''}
                  (( ''${#access_tokens[@]} == 0 )) || fields+=(${nixConfKey} "access-tokens = ''${access_tokens[*]}")
                ''}
                setKubeSecret paseo ${tokenSecret} "''${fields[@]}"
              '';
            })
          ];
        };
        homelab.kubernetes.submodules.instances.paseo = {
          args.container.volumeMounts.${tokenDir} = tokenVolume;
          config.kubernetes.resources.deployments.paseo.spec.template.spec = {
            volumes.github-tokens.secret = {
              secretName = tokenSecret;
              # The pod starts without it, and gets the tokens once setup-secrets has written them
              optional = true;
              # Keys can't hold a `/`
              items =
                map (t: { inherit (t) key path; }) tokens
                ++ lib.optional (cfg.nix.enable && tokens != [ ]) {
                  key = nixConfKey;
                  path = nixConfKey;
                };
              # Read by the group of the pod (fsGroup)
              defaultMode = 288; # 0440
            };
            initContainers.checkouts = lib.mkIf (cfg.repositories != [ ]) {
              inherit (cfg) image;
              imagePullPolicy = "Never";
              command = [ (lib.getExe checkouts) ];
              securityContext = {
                allowPrivilegeEscalation = false;
                readOnlyRootFilesystem = true;
                capabilities.drop = [ "ALL" ];
              };
              volumeMounts = {
                ${home}.name = "data";
                ${tokenDir} = tokenVolume;
                "/tmp".name = "tmp";
              };
            };
          };
        };
      };
    };
}
