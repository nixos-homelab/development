# The metrics of the relay, which serves them itself at /metrics on the WebSocket port: Alloy scrapes them there
{ inputs, ... }:
{
  lib,
  config,
  ...
}:
let
  cfg = config.homelab.paseo-relay;
in
{
  imports = [ inputs.homelab-monitoring.nixosModules.alloy ];
  options.homelab.paseo-relay.metrics.enable = lib.mkOption {
    description = "Whether Alloy scrapes the metrics of the relay.";
    type = lib.types.bool;
    default = config.homelab.alloy.enable;
    defaultText = lib.literalExpression "config.homelab.alloy.enable";
  };
  config = lib.mkIf (cfg.enable && cfg.metrics.enable) {
    # Both Services carry the label the monitor selects by; only `paseo-relay` has a port named `relay`
    homelab.alloy.monitors.paseo-relay = {
      port = "relay";
      podPort = 4000;
    };
  };
}
