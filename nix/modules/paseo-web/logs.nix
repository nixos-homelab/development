# How static-web-server's logs are parsed: 2026-12-06T19:19:11.078175007+00:00  WARN static_web_server::error_page: message,
# the target after the level, sometimes behind a span (`Server::start_server{...}: `)
{
  homelab.features.paseo-web =
    {
      lib,
      config,
      ...
    }:
    {
      config = lib.mkIf config.homelab.paseo-web.enable {
        homelab.alloy.logs = {
          formats.static-web-server.stages = ''
            stage.regex {
              expression = "^\\d{4}-\\d\\d-\\d\\dT\\S+\\s+(?P<level>[A-Z]+) (?:\\S+\\{[^}]*\\}: )?(?P<component>[\\w:]+): (?s)(?P<message>.*)$"
            }
          '';
          pods.paseo-web = {
            format = "static-web-server";
            demote = {
              # One per request
              requests.expression = "incoming request: .*";
              # Every path the app routes itself is a 404 that gets index.html
              fallback.expression = ''method=GET uri=\S* status=404 error="Not Found"'';
            };
            examples = [
              {
                lines = [
                  "2026-12-06T19:19:10.074017265+00:00  INFO static_web_server::server: log level: info"
                  ''2026-12-06T19:19:10.074998176+00:00  INFO Server::start_server{addr_str="[::]:8080" threads=4}: static_web_server::server: close time.busy=0.00ns time.idle=631ns''
                  "2026-12-06T19:19:11.078151492+00:00  INFO static_web_server::log_addr: incoming request: method=GET uri=/h/srv_abc/workspace/1"
                  ''2026-12-06T19:19:11.078175007+00:00  WARN static_web_server::error_page: method=GET uri=/h/srv_abc/workspace/1 status=404 error="Not Found"''
                  ''2026-12-06T19:19:11.082510474+00:00  WARN static_web_server::error_page: method=POST uri=/nope status=405 error="Method Not Allowed"''
                ];
                expect = [
                  {
                    message = "log level: info";
                    level = "info";
                    fields.component = "static_web_server::server";
                  }
                  {
                    message = "close time.busy=0.00ns time.idle=631ns";
                    level = "info";
                    fields.component = "static_web_server::server";
                  }
                  {
                    message = "incoming request: method=GET uri=/h/srv_abc/workspace/1";
                    level = "debug";
                    fields.component = "static_web_server::log_addr";
                  }
                  {
                    message = ''method=GET uri=/h/srv_abc/workspace/1 status=404 error="Not Found"'';
                    level = "debug";
                    fields.component = "static_web_server::error_page";
                  }
                  {
                    message = ''method=POST uri=/nope status=405 error="Method Not Allowed"'';
                    level = "warning";
                    fields.component = "static_web_server::error_page";
                  }
                ];
              }
            ];
          };
        };
      };
    };
}
