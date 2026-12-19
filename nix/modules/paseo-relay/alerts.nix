# The alert rule of the relay: connections it turned away or dropped for capacity or memory pressure. Restarts, an
# unready pod (the readiness probe follows the same capacity) and a failed scrape have the generic rules of the
# monitoring modules
{ inputs, ... }:
{
  homelab.features.paseo-relay =
    { config, lib, ... }:
    let
      g = inputs.homelab-monitoring.lib.grafana;
      cfg = config.homelab.paseo-relay;
      j = ''namespace="paseo-relay"'';
    in
    {
      config = lib.mkIf (cfg.enable && cfg.metrics.enable) {
        homelab.grafana.alerting.groups.paseo-relay.rules.shedding = g.alert {
          title = "Paseo relay shedding connections";
          query = "sum(increase(paseo_relay_connection_rejections_total{${j}}[15m]) + increase(paseo_relay_memory_pressure_disconnects_total{${j}}[15m]))";
          above = 0;
          for = "0s";
          range = 900;
          severity = "warning";
          summary = "The Paseo relay refused or closed {{ printf `%.0f` $values.B.Value }} connections in 15 minutes, at the connection limit or under memory pressure";
          dashboardUid = "workload";
        };
      };
    };
}
