{ inputs, ... }:
{
  homelab.features.paseo-relay =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      ccfg = config.homelab.cluster;
      cfg = config.homelab.paseo-relay;
      port = 4000;
      image = pkgs.dockerTools.buildImage {
        name = "cluster.local/paseo-relay";
        copyToRoot = lib.optionals cfg.debug ccfg.debugTools;
        config.Env = [
          "HOME=/tmp"
          "RELEASE_TMP=/tmp"
          # One node: no Erlang distribution, so no EPMD and no node listener. The start script reads the cookie all the
          # same and fails without it; mixRelease leaves none in the release, and none is used
          "RELEASE_DISTRIBUTION=none"
          "RELEASE_COOKIE=unused"
          # The image has no locales: without it the VM runs with latin1 file name encoding
          "ELIXIR_ERL_OPTIONS=+fnu"
        ];
        config.Entrypoint = [
          (lib.getExe cfg.package)
          "start"
        ];
      };
      # The relay listens on both families (PASEO_RELAY_HOST=::), so the Service takes those of the cluster
      ipFamilies = {
        ipFamilies = lib.optional ccfg.enableIPv4 "IPv4" ++ lib.optional ccfg.enableIPv6 "IPv6";
      }
      // lib.optionalAttrs (ccfg.enableIPv4 && ccfg.enableIPv6) { ipFamilyPolicy = "RequireDualStack"; };
    in
    {
      imports = [
        inputs.homelab-monitoring.nixosModules.alloy-contract
        inputs.homelab-monitoring.nixosModules.grafana-contract
        inputs.homelab-shared.nixosModules.cluster
        inputs.homelab-shared.nixosModules.workloads
      ];
      options.homelab.paseo-relay = {
        enable = lib.mkEnableOption "the Paseo relay, which daemons and clients of Paseo meet through" // {
          default = true;
        };
        debug = lib.mkEnableOption "debug mode";
        package = lib.mkOption {
          description = "The relay, built from the commit pinned in `_package.nix` of this module";
          type = lib.types.package;
          default = pkgs.callPackage ./_package.nix { };
          defaultText = lib.literalExpression "pkgs.callPackage ./_package.nix { }";
        };
      };
      config = lib.mkIf cfg.enable {
        homelab.cluster.images = [ image ];
        # No Gateway of its own: pods labeled `cluster.local/paseo-relay-egress: allow` reach the Service, clients outside
        # the cluster come through the Gateway of paseo-web, which routes the WebSocket path here
        homelab.kubernetes.submodules.instances.paseo-relay = {
          submodule = "workload";
          args = {
            ports.relay = port;
            container = {
              image = "${image.buildArgs.name}:${image.imageTag}";
              imagePullPolicy = "Never";
              env.PASEO_RELAY_HOST.value = "::";
              env.PASEO_RELAY_PORT.value = toString port;
              # Replaces the guard on the host's MemAvailable, which leaves out the ZFS ARC: with the ARC full the relay
              # saw a few percent free and stayed unready
              env.PASEO_RELAY_MEMORY_WATERMARK_BYTES.value = toString (512 * 1024 * 1024);
              livenessProbe.httpGet = {
                path = "/health";
                port = "relay";
              };
              # Unready while draining, under memory pressure or with every WebSocket slot taken
              readinessProbe.httpGet = {
                path = "/ready";
                port = "relay";
              };
              volumeMounts."/tmp".name = "tmp";
            };
          };
          config.kubernetes.resources = {
            deployments.paseo-relay.spec.template.spec.volumes.tmp.emptyDir = { };
            services.paseo-relay.spec = ipFamilies;
          };
        };
      };
    };
}
