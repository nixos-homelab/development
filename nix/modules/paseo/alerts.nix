# The alert rules of the daemon, from the logs in Loki (the daemon serves no metrics): off the relay, so no client reaches
# it; a crash of the worker, which the supervisor restarts inside the container, out of sight of the restart rules;
# schedules not running. Container restarts and probe failures have the generic rules of the monitoring modules
{ inputs, ... }:
{
  homelab.features.paseo =
    { config, lib, ... }:
    let
      g = inputs.homelab-monitoring.lib.grafana;
      cfg = config.homelab.paseo;
      pod = ''{namespace="paseo", container="paseo"}'';
      count = filter: "sum(count_over_time(${pod} ${filter} [10m]))";
      rule =
        args:
        g.alert (
          {
            datasource = "loki";
            above = 0;
            dashboardUid = "workload";
          }
          // args
        );
    in
    {
      options.homelab.paseo.alerts.enable = lib.mkOption {
        description = "Whether Grafana alerts on the logs of the daemon: off the relay, a crash of the worker, schedules failing.";
        type = lib.types.bool;
        default =
          config.homelab.paseo.enable
          && config.homelab.alloy.present
          && config.homelab.alloy.logs.enable
          && config.homelab.loki.present
          && config.homelab.grafana.alerting.enable;
        defaultText = lib.literalExpression ''
          config.homelab.paseo.enable && config.homelab.alloy.present && config.homelab.alloy.logs.enable && config.homelab.loki.present && config.homelab.grafana.alerting.enable
        '';
      };
      config = lib.mkIf cfg.alerts.enable {
        homelab.grafana.alerting.groups.paseo.rules = {
          # The control connection retries at most every 30 s, each failure logged, and logs each success: failures and no
          # success in 10 minutes. A relay restart reconnects within seconds
          off-relay = rule {
            title = "Paseo daemon off the relay";
            query = "${count "|= `relay_control_disconnected`"} unless ${count "|= `relay_control_connected`"}";
            for = "5m";
            severity = "warning";
            summary = "The Paseo daemon lost the relay connection {{ $values.B.Value }} times in 10 minutes without getting it back: no client reaches it";
          };
          worker-crashed = rule {
            title = "Paseo daemon worker crashed";
            query = count "|~ `^Worker (crashed|exited before successful readiness)`";
            for = "0s";
            severity = "warning";
            summary = "The worker of the Paseo daemon crashed or failed to come up {{ $values.B.Value }} times in 10 minutes";
          };
          schedule-tick = rule {
            title = "Paseo schedules failing";
            query = count "|= `Failed to process schedule tick`";
            for = "0s";
            severity = "warning";
            summary = "The Paseo daemon failed to process the schedules {{ $values.B.Value }} times in 10 minutes: due schedules may not run";
          };
        };
      };
    };
}
