# Checkouts in the home directory of the daemon, and GitHub tokens for git and gh
{ inputs, ... }:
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
  tokenSource = owner: "PASEO_GITHUB_TOKEN_${lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] owner)}";
  # The token in the script of the destination, which gets the sources as environment variables
  tokenValue = owner: "\${${tokenSource owner}:?}";
  # Nix picks the token whose `host/path` is the longest prefix of the repository: that of the owner, else the first
  # owner for every other repository on GitHub, as anonymous requests have a low rate limit
  nixConfKey = "nix.conf";
  nixAccessTokens = lib.concatStringsSep " " (
    [ "github.com=${tokenValue (lib.head cfg.git.tokenOwners)}" ]
    ++ map (owner: "github.com/${owner}=${tokenValue owner}") cfg.git.tokenOwners
  );
  # The token of the owner of the repository git asks for, by the path git sends with useHttpPath
  credentialHelper = pkgs.writeShellApplication {
    name = "git-credential-paseo";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      [[ ''${1:-} = get ]] || exit 0
      host="" path=""
      while IFS='=' read -r key value; do
        [[ -n $key ]] || break
        case $key in
          host) host=$value ;;
          path) path=$value ;;
        esac
      done
      [[ $host = github.com ]] || exit 0
      owner=''${path%%/*}
      [[ -n $owner && $owner != . && $owner != .. ]] || exit 0
      token_file=${tokenDir}/$owner
      [[ -r $token_file ]] || exit 0
      printf 'username=x-access-token\npassword=%s\n' "$(<"$token_file")"
    '';
  };
  # gh with the token of the owner of the repository it works on: that of -R/--repo, else of the remote origin of the
  # checkout it runs in. Elsewhere gh goes without one
  gh = pkgs.writeShellApplication {
    name = "gh";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
    ];
    text = ''
      repo=
      args=("$@")
      for ((i = 0; i < ''${#args[@]}; i++)); do
        case ''${args[i]} in
          -R | --repo) repo=''${args[i + 1]:-} ;;
          --repo=*) repo=''${args[i]#--repo=} ;;
          -R?*) repo=''${args[i]#-R} ;;
        esac
      done
      if [[ -z $repo ]]; then
        repo=$(git remote get-url origin 2>/dev/null || true)
      fi
      repo=''${repo#https://github.com/}
      repo=''${repo#git@github.com:}
      repo=''${repo#ssh://git@github.com/}
      repo=''${repo#github.com/}
      owner=''${repo%%/*}
      if [[ -z ''${GH_TOKEN:-} && -n $owner && $owner != */* && -r ${tokenDir}/$owner ]]; then
        GH_TOKEN=$(<"${tokenDir}/$owner")
        export GH_TOKEN
      fi
      exec ${lib.getExe pkgs.gh} "$@"
    '';
  };
  gitConfig = pkgs.writeTextDir "etc/gitconfig" (
    lib.generators.toGitINI (
      {
        url."https://github.com/".insteadOf = [
          "git@github.com:"
          "ssh://git@github.com/"
        ];
        credential."https://github.com" = {
          helper = lib.getExe credentialHelper;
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
        those that are missing over HTTPS, with the tokens of `git.tokenOwners`, and fetches the others. It never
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
      tokenOwners = lib.mkOption {
        description = ''
          GitHub users and organizations with a token for the daemon, one each: git uses the token of the owner of a
          repository for it, over HTTPS, and so does gh for the repository it works on. A fine-grained token with
          Contents: Read and write pushes; add Pull requests or Issues for gh to work with those. Each is the
          `setup-secrets` source `PASEO_GITHUB_TOKEN_<OWNER>` (upper case, `-` as `_`), typed in, and goes into the
          Secret `paseo-github` under the name of the owner. With `nix.enable`, Nix fetches `github:` inputs with them
          too: the token of the owner of the repository, the first token for every other repository on GitHub. Nix
          fetches `git+https:` and `git+ssh:` inputs on GitHub with git, which goes over HTTPS with the token of the
          owner as well.
        '';
        type = lib.types.listOf (lib.types.strMatching "[A-Za-z0-9-]+");
        default = [ ];
        example = [ "nixos-homelab" ];
      };
      nixConfigFile = lib.mkOption {
        description = "The file with the `access-tokens` of Nix for the tokens, which `nix.conf` includes, or null without tokens.";
        type = lib.types.nullOr lib.types.str;
        internal = true;
        readOnly = true;
        # Beside the tokens, named so no owner on GitHub can clash with it
        default = if cfg.git.tokenOwners == [ ] then null else "${tokenDir}/${nixConfKey}";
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
    homelab.paseo = {
      imageContents = [
        gitConfig
        gh
        credentialHelper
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
    setup-secrets = lib.mkIf (cfg.git.tokenOwners != [ ]) {
      sources = lib.listToAttrs (
        map (
          owner:
          lib.nameValuePair (tokenSource owner) (
            hllib.setup-secrets.kubeSecretSource pkgs {
              description = "GitHub token of the Paseo daemon for ${owner}";
              namespace = "paseo";
              name = tokenSecret;
              field = owner;
              # Typed in on a real machine
              test = "echo test-github-token";
            }
          )
        ) cfg.git.tokenOwners
      );
      # The tokens, and with Nix its configuration for them, derived here so it follows the tokens
      destinations = [
        (hllib.setup-secrets.clusterDestination pkgs {
          logPrefix = "Paseo (GitHub tokens)";
          requires = map tokenSource cfg.git.tokenOwners;
          outputs = [ "kube:paseo/${tokenSecret}" ];
          script = ''
            ${lib.optionalString cfg.nix.enable ''
              nix_conf="access-tokens = ${nixAccessTokens}"
            ''}
            setKubeSecret paseo ${tokenSecret} ${
              lib.concatMapStrings (owner: "${owner} \"${tokenValue owner}\" ") cfg.git.tokenOwners
            }${lib.optionalString cfg.nix.enable "${nixConfKey} \"$nix_conf\""}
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
}
