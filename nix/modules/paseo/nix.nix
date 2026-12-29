# Nix in the pod, with a separate store on a volume mounted at /nix in the daemon container.
#
# The image runs from the /nix/store inside it, which the volume hides. So before the daemon starts, a container of the
# same image, which still sees that store, copies the store paths of the image the volume lacks into it and registers
# them in the database of the volume, with a GC root for them. The daemon then runs from the copy, and Nix works on a plain writable
# /nix as a single user: what it builds runs like anything else. A store with another root (`local?root=...`) would
# run what it builds only in a mount namespace, which the pod doesn't get. Each new image adds the paths it brings, and those of
# the image before become garbage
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
      inherit (cfg) home;
      # Where the seeding container mounts the volume
      seedRoot = "/seed";
      nixConf = pkgs.writeTextDir "etc/nix/nix.conf" ''
        experimental-features = nix-command flakes
        # The volume: no daemon, a single user
        store = local
        build-users-group =
        # Builds would need user namespaces, which the pod doesn't get
        sandbox = false
        substituters = ${lib.concatStringsSep " " cfg.nix.substituters}
        trusted-public-keys = ${lib.concatStringsSep " " cfg.nix.trustedPublicKeys}
        ${lib.optionalString (cfg.git.nixConfigFile != null) ''
          # The GitHub tokens, from their Secret, so a new token counts without a restart. Missing until setup-secrets wrote
          # them
          !include ${cfg.git.nixConfigFile}
        ''}
      '';
      # The paths of the image, a store path that refers to all of them, for the GC root
      imageRoots = pkgs.writeText "paseo-image-roots" (
        lib.concatMapStrings (p: "${p}\n") cfg.imageContents
      );
      closure = pkgs.closureInfo { rootPaths = [ imageRoots ]; };
      # Copies under a temporary name first, so a copy that stops halfway doesn't count as there
      seed = pkgs.writeShellApplication {
        name = "paseo-nix-seed";
        runtimeInputs = [
          pkgs.coreutils
          cfg.nix.package
        ];
        text = ''
          store=${seedRoot}/nix/store
          mkdir -p "$store" ${seedRoot}/nix/var/nix/gcroots
          copied=0
          while read -r path; do
            name=''${path#/nix/store/}
            [[ -e $store/$name ]] && continue
            # A store path is read-only, and so is what an earlier start copied of it before it stopped
            if [[ -e $store/.seed-$name ]]; then
              chmod -R u+w "$store/.seed-$name"
              rm -rf "$store/.seed-$name"
            fi
            cp -a "$path" "$store/.seed-$name"
            mv "$store/.seed-$name" "$store/$name"
            copied=$((copied + 1))
          done <${closure}/store-paths
          echo "Copied $copied of $(wc -l <${closure}/store-paths) store paths of the image"
          nix-store --store 'local?root=${seedRoot}' --load-db <${closure}/registration
          ln -sfn ${imageRoots} ${seedRoot}/nix/var/nix/gcroots/paseo-image
        '';
      };
      # Once every interval, counted from a stamp on the volume so restarts don't reset it. The first start sets the stamp
      gc = pkgs.writeShellApplication {
        name = "paseo-nix-gc";
        runtimeInputs = [
          pkgs.coreutils
          cfg.nix.package
        ];
        text = ''
          stamp=/nix/var/nix/paseo-gc.stamp
          interval=${toString cfg.nix.gc.interval}
          [[ -e $stamp ]] || touch "$stamp"
          while :; do
            if (( $(date +%s) - $(stat -c %Y "$stamp") >= interval )); then
              echo "Collecting garbage"
              if nix-collect-garbage ${lib.escapeShellArgs cfg.nix.gc.options}; then
                touch "$stamp"
              else
                echo "Collecting garbage failed" >&2
              fi
            fi
            sleep 3600
          done
        '';
      };
      lockedDown = {
        allowPrivilegeEscalation = false;
        readOnlyRootFilesystem = true;
        capabilities.drop = [ "ALL" ];
      };
    in
    {
      options.homelab.paseo.nix = {
        enable = lib.mkEnableOption ''
          Nix for the agents, with a separate store on a volume of `storage` mounted at `/nix`, single-user and without
          the build sandbox. Before the daemon starts, the store paths of the image are copied into it, so the daemon runs
          from there
        '';
        package = lib.mkPackageOption pkgs "nix" { };
        storage = lib.mkOption {
          description = "Size of the volume with the Nix store.";
          type = lib.types.str;
          default = "100Gi";
        };
        substituters = lib.mkOption {
          description = "Binary caches Nix substitutes from.";
          type = lib.types.listOf lib.types.str;
          default = [ "https://cache.nixos.org" ];
        };
        trustedPublicKeys = lib.mkOption {
          description = "Keys of the binary caches.";
          type = lib.types.listOf lib.types.str;
          default = [ "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=" ];
        };
        gc = {
          interval = lib.mkOption {
            description = ''
              Seconds between two garbage collections of the store, by a container beside the daemon. What the image
              holds, the profiles and the GC roots of the agents (`result` links, say) stay, as do the store paths their
              processes use.
            '';
            type = lib.types.ints.positive;
            default = 7 * 24 * 60 * 60;
            defaultText = lib.literalExpression "7 * 24 * 60 * 60";
          };
          options = lib.mkOption {
            description = "Arguments of `nix-collect-garbage`.";
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [
              "--delete-older-than"
              "30d"
            ];
          };
        };
      };
      config = lib.mkIf (cfg.enable && cfg.nix.enable) {
        homelab.paseo = {
          imageContents = [
            cfg.nix.package
            nixConf
            gc
          ];
          # Run from the store of the image, before the volume has the copy
          imageSetupContents = [ seed ];
          imageEnvironment = {
            # Where the profile of `nix profile install` is
            PATH = lib.mkForce "/bin:/usr/bin:${home}/.nix-profile/bin";
            NIX_CONF_DIR = "/etc/nix";
          };
        };
        homelab.kubernetes.submodules.instances.paseo = {
          args.container.volumeMounts."/nix".name = "nix";
          config.kubernetes.resources = {
            persistentVolumeClaims.paseo-nix = {
              metadata.labels."app.kubernetes.io/name" = "paseo";
              spec = {
                accessModes = [ "ReadWriteOnce" ];
                resources.requests.storage = cfg.nix.storage;
                volumeMode = "Filesystem";
              };
            };
            deployments.paseo.spec.template.spec = {
              volumes.nix.persistentVolumeClaim.claimName = "paseo-nix";
              # So the garbage collector sees the store paths the processes of the agents use
              shareProcessNamespace = true;
              # Before the containers that mount the volume, which run from it
              initContainers.nix-seed = {
                inherit (cfg) image;
                imagePullPolicy = "Never";
                # imageSetupContents carries the script. Keeping its context here builds
                # every package in the image just to render the manifest.
                command = [ (builtins.unsafeDiscardStringContext (lib.getExe seed)) ];
                securityContext = lockedDown;
                volumeMounts = {
                  "${seedRoot}/nix".name = "nix";
                  "/tmp".name = "tmp";
                };
              };
              containers.nix-gc = {
                inherit (cfg) image;
                imagePullPolicy = "Never";
                command = [ (lib.getExe gc) ];
                securityContext = lockedDown;
                # The home directory at the same path, so the GC roots that point into it count
                volumeMounts = {
                  "/nix".name = "nix";
                  ${home}.name = "data";
                  "/tmp".name = "tmp";
                };
              };
            };
          };
        };
      };
    };
}
