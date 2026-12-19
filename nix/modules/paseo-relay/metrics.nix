# The metrics of the relay, which serves them itself at /metrics on the WebSocket port: Alloy scrapes them there
{
  homelab.features.paseo-relay =
    {
      lib,
      config,
      ...
    }:
    let
      cfg = config.homelab.paseo-relay;
    in
    {
      options.homelab.paseo-relay.metrics.enable = lib.mkOption {
        description = "Whether Alloy scrapes the metrics of the relay.";
        type = lib.types.bool;
        default = config.homelab.alloy.present;
        defaultText = lib.literalExpression "config.homelab.alloy.present";
      };
      config = lib.mkIf (cfg.enable && cfg.metrics.enable) {
        # The port of the Service `paseo-relay`; the Gateway of paseo-web routes only /ws to the relay, never /metrics
        homelab.alloy.monitors.paseo-relay = {
          port = "relay";
          podPort = 4000;
        };
      };
    };
}
