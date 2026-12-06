# The Paseo web app for browsers, behind a Gateway: the browser build that Paseo bundles as the web UI of the daemon,
# served here as static files. It has no daemon of its own: it pairs with daemons through pairing links
# (`<appBaseUrl>/#offer=...`) and reaches them through the relay their offer names, as the phone app does
{ inputs, self, ... }:
{
  lib,
  pkgs,
  config,
  ...
}:
let
  ccfg = config.homelab.cluster;
  cfg = config.homelab.paseo-web;
  port = 8080;
  # The same export as app.paseo.sh (`expo export --platform web`), with precompressed .br and .gz next to each file
  root = "${cfg.package}/lib/paseo/packages/server/dist/server/web-ui";
  # The store gives every file the same modification time, so a browser revalidating a file would always keep the one
  # it has. Only the bundles under /_expo/static carry a hash of their content in their name; index.html, also served
  # for every path the app routes itself, has to come fresh each time to point at the bundles of the current version
  settings = (pkgs.formats.toml { }).generate "paseo-web.toml" {
    general.cache-control-headers = false;
    advanced.headers = [
      {
        source = "**";
        headers.Cache-Control = "no-store";
      }
      {
        source = "/_expo/static/**";
        headers.Cache-Control = "public, max-age=31536000, immutable";
      }
    ];
  };
  image = pkgs.dockerTools.buildImage {
    name = "cluster.local/paseo-web";
    copyToRoot = lib.optionals cfg.debug ccfg.debugTools;
    config.Entrypoint = [
      (lib.getExe pkgs.static-web-server)
      "--host=::"
      "--port=${toString port}"
      "--root=${root}"
      "--config-file=${settings}"
      # The app routes itself (/h/<server>/...): paths without a file get index.html
      "--page-fallback=${root}/index.html"
      "--compression-static"
      "--health"
      "--log-level=info"
    ];
  };
  # Paseo of the paseo module when the configuration has it, so the web app and the daemon are the same version
  paseo = config.homelab.paseo.package or (import ../paseo/package.nix { inherit inputs pkgs; });
in
{
  options.homelab.paseo-web = {
    enable = lib.mkEnableOption "the Paseo web app, for browsers that reach Paseo daemons through the relay";
    debug = lib.mkEnableOption "debug mode";
    package = lib.mkOption {
      description = "Paseo, whose browser build of the web app is served (`lib/paseo/packages/server/dist/server/web-ui`).";
      type = lib.types.package;
      default = paseo;
      defaultText = lib.literalMD "`homelab.paseo.package` when the configuration has the `paseo` module, else Paseo 0.19.2 built from the `paseo` flake input";
    };
    hostname = lib.mkOption {
      description = "DNS name of the Gateway of the web app, which serves it over HTTPS.";
      type = lib.types.str;
      default = "paseo.${config.homelab.workloads.domain}";
      defaultText = lib.literalExpression ''"paseo.''${config.homelab.workloads.domain}"'';
    };
  };
  imports = [
    inputs.homelab-shared.nixosModules.cluster
    inputs.homelab-shared.nixosModules.workloads
  ]
  ++ self.lib.importsApply [
    ./homepage.nix
    ./logs.nix
  ];
  config = lib.mkIf cfg.enable {
    homelab.cluster.images = [ image ];
    homelab.kubernetes.submodules.instances.paseo-web = {
      submodule = "workload";
      args = {
        ports.web = port;
        ingressPort = port;
        gateway = {
          subdomain = null;
          domain = cfg.hostname;
        };
        container = {
          image = "${image.buildArgs.name}:${image.imageTag}";
          imagePullPolicy = "Never";
          livenessProbe.httpGet = {
            path = "/health";
            port = "web";
          };
          readinessProbe.httpGet = {
            path = "/health";
            port = "web";
          };
        };
      };
    };
  };
}
