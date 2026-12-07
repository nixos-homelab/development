# The MCP server of Grafana for the agents: read tools only, as a Viewer. Grafana trusts the login headers of whatever
# reaches it (auth.proxy of the grafana module), so read-only holds by what the server sends, not by a credential
{ ... }:
{
  lib,
  pkgs,
  config,
  ...
}:
let
  cfg = config.homelab.paseo;
  # Left out: api, a raw request to any endpoint that --disable-write doesn't cover, and the tools of Grafana Cloud
  server = pkgs.writeShellApplication {
    name = "paseo-grafana-mcp";
    runtimeInputs = [ pkgs.mcp-grafana ];
    text = ''
      export GRAFANA_URL=${lib.escapeShellArg cfg.grafana.url}
      export GRAFANA_EXTRA_HEADERS=${
        lib.escapeShellArg (
          builtins.toJSON {
            X-WEBAUTH-USER = cfg.grafana.user;
            X-WEBAUTH-ROLE = "Viewer";
          }
        )
      }
      exec mcp-grafana -t stdio --disable-write \
        --enabled-tools search,datasource,prometheus,loki,alerting,dashboard,folder,navigation,annotations
    '';
  };
in
{
  options.homelab.paseo.grafana = {
    enable = lib.mkEnableOption ''
      the MCP server of Grafana (mcp-grafana) for the agents, with the read tools only, signed in as a Viewer through
      the login headers Grafana trusts, and egress to Grafana
    '';
    url = lib.mkOption {
      description = "Where the pod reaches Grafana.";
      type = lib.types.str;
      default = "http://grafana.grafana:3000";
    };
    user = lib.mkOption {
      description = "The Grafana user the server signs in as (`X-WEBAUTH-USER`), which Grafana creates at the first request.";
      type = lib.types.str;
      default = "paseo";
    };
  };
  config = lib.mkIf (cfg.enable && cfg.grafana.enable) {
    homelab.paseo = {
      allowEgress = [ "grafana" ];
      imageContents = [ server ];
      mcpServers.grafana.command = lib.getExe server;
    };
  };
}
