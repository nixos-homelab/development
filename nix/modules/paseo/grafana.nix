# The namespace of the daemon in the `development` area of the Home dashboard, whose CPU, memory and traffic graphs sum
# the containers by area. It serves no metrics for a row of its own; the Logs row of the Workload dashboard shows the
# lines
{ inputs, ... }:
{ config, lib, ... }:
{
  imports = [ inputs.homelab-monitoring.nixosModules.grafana-contract ];
  config.homelab.grafana.home.areas.development.namespaces = lib.mkIf config.homelab.paseo.enable [
    "paseo"
  ];
}
