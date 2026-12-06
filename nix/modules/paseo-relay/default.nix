{ inputs, self, ... }:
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
  labels."app.kubernetes.io/name" = "paseo-relay";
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
  # The relay listens on both families (PASEO_RELAY_HOST=::), so the Services take those of the cluster
  ipFamilies = {
    ipFamilies = lib.optional ccfg.enableIPv4 "IPv4" ++ lib.optional ccfg.enableIPv6 "IPv6";
  }
  // lib.optionalAttrs (ccfg.enableIPv4 && ccfg.enableIPv6) { ipFamilyPolicy = "RequireDualStack"; };
in
{
  options.homelab.paseo-relay = {
    enable = lib.mkEnableOption "the Paseo relay, which daemons and clients of Paseo meet through";
    debug = lib.mkEnableOption "debug mode";
    package = lib.mkOption {
      description = "The relay, built from the commit pinned in `package.nix` of this module";
      type = lib.types.package;
      default = pkgs.callPackage ./package.nix { };
      defaultText = lib.literalExpression "pkgs.callPackage ./package.nix { }";
    };
    hostname = lib.mkOption {
      description = ''
        DNS name of the LoadBalancer Service `paseo-relay-external`, published by external-dns. The address Paseo
        daemons and clients use to reach the relay, on port ${toString port}.
      '';
      type = lib.types.str;
      default = "paseo-relay.${config.homelab.workloads.domain}";
      defaultText = lib.literalExpression ''"paseo-relay.''${config.homelab.workloads.domain}"'';
    };
    reservedIPs = lib.mkOption {
      description = "Reserved IPs for the Paseo relay loadbalancer";
      type = lib.types.listOf lib.types.str;
      default = [ ];
    };
  };
  imports = [
    inputs.homelab-shared.nixosModules.cluster
    inputs.homelab-shared.nixosModules.workloads
  ]
  ++ self.lib.importsApply [
    ./logs.nix
    ./metrics.nix
    ./grafana.nix
    ./alerts.nix
  ];
  config = lib.mkIf cfg.enable {
    homelab.cluster.images = [ image ];
    # No Gateway and no worldPorts: only pods labeled `cluster.local/paseo-relay-egress: allow` reach the relay, through
    # either Service
    homelab.kubernetes.submodules.instances.paseo-relay = {
      submodule = "workload";
      args = {
        ports.relay = port;
        container = {
          image = "${image.buildArgs.name}:${image.imageTag}";
          imagePullPolicy = "Never";
          env.PASEO_RELAY_HOST.value = "::";
          env.PASEO_RELAY_PORT.value = toString port;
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
        # Clients on the client VPN route the addresses of the default loadbalancer pool, not those of Services.
        # Plain WebSocket: Paseo encrypts end to end
        services.paseo-relay-external = {
          metadata = {
            inherit labels;
            annotations = {
              "external-dns.alpha.kubernetes.io/hostname" = cfg.hostname;
            }
            // lib.optionalAttrs (cfg.reservedIPs != [ ]) {
              "lbipam.cilium.io/ips" = lib.join "," cfg.reservedIPs;
            };
          };
          spec = ipFamilies // {
            type = "LoadBalancer";
            selector = labels;
            # Named apart from the port of `paseo-relay`, which the metrics monitor scrapes by name
            ports.external = {
              inherit port;
              targetPort = port;
            };
          };
        };
      };
    };
  };
}
