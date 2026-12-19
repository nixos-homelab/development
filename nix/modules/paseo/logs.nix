# How the logs of the daemon are parsed. The worker logs pino JSON ({"level":30,...,"module":"relay-transport",
# "msg":"relay_control_connected"}, a `module` per child logger, the last one the most specific), the supervisor plain
# lines ([DaemonRunner] message) and Node warnings ((node:26176) ExperimentalWarning: message, a hint on the next
# line), all on stdout and stderr. The daemon also writes the JSON lines to ~/.paseo/daemon.log on the volume
{
  homelab.features.paseo =
    {
      lib,
      config,
      ...
    }:
    {
      config = lib.mkIf config.homelab.paseo.enable {
        homelab.alloy.logs = {
          formats.paseo = {
            # A record starts at a JSON object, a supervisor line or a Node warning; indented lines and the `(Use ...)` hint
            # of Node belong to the one before
            firstline = "^(?:[^\\s(]|\\(node:)";
            stages = ''
              stage.json {
                expressions = { message = "msg", level = "level", "f.module" = "module", "f.component" = "component", error = "err.message" }
              }
              stage.regex {
                expression = "^\\[(?P<component>[A-Za-z]+)\\] (?s)(?P<message>.*)$"
              }
              stage.regex {
                expression = "^\\(node:(?P<pid>\\d+)\\) (?P<level>[A-Za-z]*Warning): (?s)(?P<message>.*)$"
              }
              // The supervisor has no levels; a worker that died, or never came up, is an error
              stage.regex {
                expression = "^\\[[A-Za-z]+\\] (?P<died>Worker crashed|Worker exited before successful readiness|Worker spawn failed|Failed to resolve worker entry)"
              }
              stage.template {
                source   = "level"
                template = "{{ if .died }}error{{ else }}{{ regexReplaceAll \"^[A-Za-z]*Warning$\" .Value \"warning\" }}{{ end }}"
              }
            '';
            # pino
            levels = {
              debug = [
                "10"
                "20"
              ];
              info = [ "30" ];
              warning = [ "40" ];
              error = [
                "50"
                "60"
              ];
            };
          };
          pods.paseo = {
            format = "paseo";
            examples = [
              {
                lines = [
                  "[DaemonRunner] Starting daemon worker (IPC restart and crash restart enabled)"
                  "(node:26176) ExperimentalWarning: SQLite is an experimental feature and might change at any time"
                  "(Use `node --trace-warnings ...` to show where the warning was created)"
                  ''{"level":30,"time":1796584743557,"pid":26176,"hostname":"paseo-7d9f8b6c5-x2k4p","daemonVersion":"0.19.2","module":"bootstrap","host":"127.0.0.1","port":6767,"authRequired":true,"elapsed":"158ms","msg":"Server listening on http://127.0.0.1:6767"}''
                  ''{"level":40,"time":1796584746378,"pid":26176,"hostname":"paseo-7d9f8b6c5-x2k4p","daemonVersion":"0.19.2","module":"bootstrap","module":"relay-transport","err":{"type":"Error","message":"connect ECONNREFUSED 10.43.12.34:4000","stack":"Error: connect ECONNREFUSED 10.43.12.34:4000\n    at TCPConnectWrap.afterConnect [as oncomplete] (node:net:1638:16)","errno":-111,"code":"ECONNREFUSED","syscall":"connect","address":"10.43.12.34","port":4000},"connectionId":1,"msg":"relay_error"}''
                  "Listening on 127.0.0.1:6767 (PID 26165)"
                  "[DaemonRunner] Worker crashed (code 1). Restarting worker..."
                ];
                expect = [
                  {
                    message = "Starting daemon worker (IPC restart and crash restart enabled)";
                    level = "info";
                    fields.component = "DaemonRunner";
                  }
                  {
                    message = lib.concatStringsSep "\n" [
                      "SQLite is an experimental feature and might change at any time"
                      "(Use `node --trace-warnings ...` to show where the warning was created)"
                    ];
                    level = "warning";
                    fields.pid = "26176";
                  }
                  {
                    message = "Server listening on http://127.0.0.1:6767";
                    level = "info";
                    fields.component = "bootstrap";
                  }
                  {
                    message = "relay_error";
                    level = "warning";
                    fields = {
                      component = "relay-transport";
                      error = "connect ECONNREFUSED 10.43.12.34:4000";
                    };
                  }
                  {
                    message = "Listening on 127.0.0.1:6767 (PID 26165)";
                    level = "info";
                  }
                  {
                    message = "Worker crashed (code 1). Restarting worker...";
                    level = "error";
                    fields.component = "DaemonRunner";
                  }
                ];
              }
            ];
          };
        };
      };
    };
}
