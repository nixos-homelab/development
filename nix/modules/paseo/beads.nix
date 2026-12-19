# br, the beads issue tracker, for the agents: the MCP server of br on the graph of one checkout, and a container that
# commits and pushes that graph whenever it changes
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
      repo = "${home}/Workspace/${cfg.beads.repository}";
      beadsDir = "${repo}/.beads";
      # Off the home volume: br installs a new database with renameat2(RENAME_NOREPLACE), which NFS rejects. A new pod
      # starts with an empty one, and br builds the database again from issues.jsonl
      dbDir = "/var/lib/beads";
      db = "${dbDir}/beads.db";
      # BD_DB moves the database for every br command, unlike BEADS_DB. br then looks for the graph and the JSONL next to
      # the database, unless BEADS_DIR and BEADS_JSONL say where they are
      env = {
        BD_DB = db;
        BEADS_DIR = beadsDir;
        BEADS_JSONL = "${beadsDir}/issues.jsonl";
      };
      # On each change of the JSONL, and every 5 minutes for what came while it ran. The database and the SQLite journal
      # change all the time and don't count
      sync = pkgs.writeShellApplication {
        name = "paseo-beads-sync";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.inotify-tools
          cfg.beads.syncPackage
        ];
        text = ''
          repo=${lib.escapeShellArg repo}
          while :; do
            if [[ ! -d $repo/.beads ]]; then
              echo "No beads graph in $repo yet" >&2
              sleep 300
              continue
            fi
            status=0
            inotifywait -qq -t 300 -e close_write,moved_to,create,delete \
              --include '/issues\.jsonl$' "$repo/.beads" || status=$?
            # 2 is the timeout
            if (( status == 1 )); then
              sleep 60
            fi
            ${lib.getExe cfg.beads.syncPackage} "$repo" || echo "Syncing the beads graph failed" >&2
          done
        '';
      };
    in
    {
      options.homelab.paseo.beads = {
        package = lib.mkOption {
          description = ''
            br ([beads_rust](https://github.com/Dicklesworthstone/beads_rust)), built with the MCP server: on the PATH, and
            `br serve` as the MCP server `beads` on the graph of `repository`, which `br` works on from any directory.
            Unfree: allow it with `nixpkgs.config.allowUnfreePredicate`.
          '';
          type = lib.types.nullOr lib.types.package;
          default = null;
        };
        repository = lib.mkOption {
          description = "The checkout with the beads graph (`.beads/`), relative to `~/Workspace`: one of `repositories`.";
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "agent/beads";
        };
        syncPackage = lib.mkOption {
          description = ''
            What commits and pushes the graph of `repository`, run by a container beside the daemon with the checkout as
            the only argument, each time `.beads/issues.jsonl` changes, and every 5 minutes.
            Null runs none.
          '';
          type = lib.types.nullOr lib.types.package;
          default = null;
        };
      };
      config = lib.mkIf (cfg.enable && cfg.beads.repository != null) (
        lib.mkMerge [
          {
            homelab.paseo.imageEnvironment = env;
            homelab.kubernetes.submodules.instances.paseo = {
              args.container.volumeMounts.${dbDir}.name = "beads";
              config.kubernetes.resources.deployments.paseo.spec.template.spec.volumes.beads.emptyDir = { };
            };
          }
          (lib.mkIf (cfg.beads.package != null) {
            homelab.paseo = {
              imageContents = [ cfg.beads.package ];
              mcpServers.beads = {
                command = lib.getExe cfg.beads.package;
                args = [ "serve" ];
                env = env // {
                  RUST_LOG = "error";
                };
              };
            };
          })
          (lib.mkIf (cfg.beads.syncPackage != null) {
            homelab.paseo.imageContents = [ sync ];
            homelab.kubernetes.submodules.instances.paseo.config.kubernetes.resources.deployments.paseo.spec.template.spec.containers.beads-sync =
              {
                inherit (cfg) image;
                imagePullPolicy = "Never";
                command = [ (lib.getExe sync) ];
                securityContext = {
                  allowPrivilegeEscalation = false;
                  readOnlyRootFilesystem = true;
                  capabilities.drop = [ "ALL" ];
                };
                volumeMounts = {
                  ${home}.name = "data";
                  ${dbDir}.name = "beads";
                  "/run/secrets/github" = {
                    name = "github-tokens";
                    readOnly = true;
                  };
                  "/tmp".name = "tmp";
                };
              };
          })
        ]
      );
    };
}
