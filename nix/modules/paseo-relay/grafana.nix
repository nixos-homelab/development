# The row of the relay on the Workload dashboard, from the metrics it serves
# Its namespace counts toward the `development` area of the Home dashboard, whose CPU, memory and traffic graphs sum
# the containers by area
{ inputs, ... }:
{
  homelab.features.paseo-relay =
    { config, lib, ... }:
    let
      g = inputs.homelab-monitoring.lib.grafana;
      cfg = config.homelab.paseo-relay;
      j = ''namespace="paseo-relay"'';
      bars = {
        drawStyle = "bars";
        stacking.mode = "normal";
        fillOpacity = 70;
        lineWidth = 0;
      };
    in
    {
      options.homelab.paseo-relay.grafana.enable = lib.mkOption {
        description = "Whether the Workload dashboard has the row of the relay.";
        type = lib.types.bool;
        default =
          config.homelab.paseo-relay.enable
          && config.homelab.paseo-relay.metrics.enable
          && config.homelab.alloy.present
          && config.homelab.grafana.present;
        defaultText = lib.literalExpression ''
          config.homelab.paseo-relay.enable && config.homelab.paseo-relay.metrics.enable && config.homelab.alloy.present && config.homelab.grafana.present
        '';
      };
      config = lib.mkMerge [
        {
          homelab.grafana.home.areas.development.namespaces = lib.mkIf cfg.enable [ "paseo-relay" ];
        }
        (lib.mkIf cfg.grafana.enable {
          homelab.grafana.drilldown.rows.paseo-relay = {
            workload = "paseo-relay";
            row = g.row { title = "Paseo relay"; } (
              g.pack [
                {
                  w = 6;
                  h = 4;
                  panel = g.stat {
                    title = "Admitting";
                    description = "Whether the relay takes new connections: not while it drains, under memory pressure or with every WebSocket slot taken (the readiness probe)";
                    queries = [ (g.prom "min(paseo_relay_ready{${j}})" { }) ];
                    mappings = [
                      {
                        type = "value";
                        options = {
                          "0" = {
                            text = "No";
                            color = "red";
                          };
                          "1" = {
                            text = "Yes";
                            color = "green";
                          };
                        };
                      }
                    ];
                  };
                }
                {
                  w = 6;
                  h = 4;
                  panel = g.stat {
                    title = "WebSockets";
                    description = "Open WebSocket connections: a control connection per daemon, and two for each connected client: the connection of the client and one the daemon opens for it";
                    decimals = 0;
                    queries = [ (g.prom "sum(paseo_relay_active_websockets{${j}})" { }) ];
                  };
                }
                {
                  w = 6;
                  h = 4;
                  panel = g.stat {
                    title = "Sessions";
                    description = "Relay sessions: one per daemon the relay has seen connect, while the daemon or a client of it stays connected";
                    decimals = 0;
                    queries = [ (g.prom "sum(paseo_relay_active_sessions{${j}})" { }) ];
                  };
                }
                {
                  w = 6;
                  h = 4;
                  panel = g.stat {
                    title = "Relayed";
                    description = "Payload bytes the relay forwarded between daemons and clients, end-to-end encrypted";
                    unit = "Bps";
                    queries = [
                      (g.prom "sum(rate(paseo_relay_bytes_forwarded_total{${j}}[$__rate_interval]))" { })
                    ];
                  };
                }
                {
                  w = 12;
                  h = 8;
                  panel = g.timeseries {
                    title = "Connections";
                    description = "Open WebSockets and sessions over time";
                    decimals = 0;
                    queries = [
                      (g.prom "sum(paseo_relay_active_websockets{${j}})" { legend = "WebSockets"; })
                      (g.prom "sum(paseo_relay_active_sessions{${j}})" { legend = "sessions"; })
                    ];
                  };
                }
                {
                  w = 12;
                  h = 8;
                  panel = g.timeseries {
                    title = "Traffic";
                    description = "Payload bytes the relay forwarded";
                    queries = [
                      (g.prom "sum(rate(paseo_relay_bytes_forwarded_total{${j}}[$__rate_interval]))" {
                        legend = "bytes";
                      })
                    ];
                    unit = "Bps";
                  };
                }
                {
                  w = 12;
                  h = 8;
                  panel = g.timeseries {
                    title = "Turned away and dropped";
                    description = "Connections the relay refused at capacity or under memory pressure, WebSockets it closed for memory pressure or for a client too slow to take the messages, and client handshakes it rejected for an invalid key, as bars";
                    decimals = 0;
                    noValue = "None";
                    legend = "right";
                    custom = bars;
                    queryOptions.maxDataPoints = 60;
                    queries =
                      lib.mapAttrsToList
                        (
                          legend: metric:
                          g.prom "sum(increase(${metric}{${j}}[$__interval])) > 0" {
                            inherit legend;
                          }
                        )
                        {
                          refused = "paseo_relay_connection_rejections_total";
                          "memory pressure" = "paseo_relay_memory_pressure_disconnects_total";
                          "slow client" = "paseo_relay_slow_consumer_disconnects_total";
                          "bad handshake" = "paseo_relay_handshake_rejected_total";
                        };
                  };
                }
                {
                  w = 12;
                  h = 8;
                  panel = g.timeseries {
                    title = "Delivery wait";
                    description = "How long a sender waited for the relay to hand the message on, at the median and the 95th percentile; the buckets end at 10 s";
                    unit = "s";
                    queries = [
                      (g.prom
                        "histogram_quantile(0.5, sum by (le) (rate(paseo_relay_delivery_wait_seconds_bucket{${j}}[$__rate_interval])))"
                        { legend = "median"; }
                      )
                      (g.prom
                        "histogram_quantile(0.95, sum by (le) (rate(paseo_relay_delivery_wait_seconds_bucket{${j}}[$__rate_interval])))"
                        { legend = "95th percentile"; }
                      )
                    ];
                  };
                }
              ]
            );
          };
        })
      ];
    };
}
