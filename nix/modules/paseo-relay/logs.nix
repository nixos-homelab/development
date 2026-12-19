# How the logs of the relay are parsed: the default format of the Elixir Logger, 18:30:34.816 [notice] message, each
# record after a blank line. A failed boot prints the reports of the runtime unprefixed (ERROR! ..., Kernel pid
# terminated ...); those are errors
{
  homelab.features.paseo-relay =
    {
      lib,
      config,
      ...
    }:
    {
      config = lib.mkIf config.homelab.paseo-relay.enable {
        homelab.alloy.logs = {
          formats.elixir-logger = {
            # Continuation lines are indented, or start a term or an exception the record before printed: `}) for reason`,
            # `** (MatchError)`
            firstline = "^[^\\s}*]";
            stages = ''
              // The blank line before the first record has no record to join
              stage.drop {
                expression = "^\\s*$"
              }
              stage.regex {
                expression = "^\\d\\d:\\d\\d:\\d\\d\\.\\d{3} \\[(?P<level>[a-z]+)\\] (?s)(?P<message>.*)$"
              }
              stage.template {
                source   = "level"
                template = "{{ if .Value }}{{ .Value }}{{ else }}error{{ end }}"
              }
            '';
          };
          pods.paseo-relay = {
            format = "elixir-logger";
            examples = [
              {
                lines = [
                  ""
                  "18:30:34.816 [notice] [scope: :paseo_relay_owners, event: :tables_created]"
                  ""
                  "18:31:12.614 [notice] SIGTERM received - shutting down"
                  ""
                ];
                expect = [
                  {
                    message = "[scope: :paseo_relay_owners, event: :tables_created]";
                    level = "info";
                  }
                  {
                    message = "SIGTERM received - shutting down";
                    level = "info";
                  }
                ];
              }
              # Another process on the port, at boot
              {
                lines = [
                  "20:23:15.943 [error] Failed to start Ranch listener PaseoRelay.Listener in :ranch_tcp:listen(%{"
                  "  num_acceptors: 100,"
                  "  max_connections: 500,"
                  "  num_conns_sups: 100"
                  "}) for reason :eaddrinuse (address already in use)"
                  ""
                  "Kernel pid terminated (application_controller) (\"{application_start_failure,paseo_relay,{{shutdown,{failed_to_start_child,'Elixir.PaseoRelay.RuntimeSupervisor'}}}}\")\r"
                ];
                expect = [
                  {
                    message = lib.concatStringsSep "\n" [
                      "Failed to start Ranch listener PaseoRelay.Listener in :ranch_tcp:listen(%{"
                      "  num_acceptors: 100,"
                      "  max_connections: 500,"
                      "  num_conns_sups: 100"
                      "}) for reason :eaddrinuse (address already in use)"
                    ];
                    level = "error";
                  }
                  {
                    message = "Kernel pid terminated (application_controller) (\"{application_start_failure,paseo_relay,{{shutdown,{failed_to_start_child,'Elixir.PaseoRelay.RuntimeSupervisor'}}}}\")";
                    level = "error";
                  }
                ];
              }
              # A bad setting, read before the Logger starts
              {
                lines = [
                  "ERROR! Config provider Config.Reader failed with:"
                  "** (MatchError) no match of right hand side value:"
                  ""
                  "    {:error, \"PASEO_RELAY_PORT must be an integer between 1 and 65535\"}"
                  ""
                  "Runtime terminating during boot ({{badmatch,{error,<<\"PASEO_RELAY_PORT must be an integer between 1 and 65535\">>}},[]})\r"
                ];
                expect = [
                  {
                    message = lib.concatStringsSep "\n" [
                      "ERROR! Config provider Config.Reader failed with:"
                      "** (MatchError) no match of right hand side value:"
                      ""
                      "    {:error, \"PASEO_RELAY_PORT must be an integer between 1 and 65535\"}"
                    ];
                    level = "error";
                  }
                  {
                    message = "Runtime terminating during boot ({{badmatch,{error,<<\"PASEO_RELAY_PORT must be an integer between 1 and 65535\">>}},[]})";
                    level = "error";
                  }
                ];
              }
            ];
          };
        };
      };
    };
}
