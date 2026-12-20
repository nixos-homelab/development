{
  homelab.features.mcp =
    { lib, ... }:
    let
      inherit (lib) mkOption types;
    in
    {
      options.homelab.mcp.servers = mkOption {
        description = ''
          MCP servers of the workloads, for the agents that use them. Each workload module declares its own whether the
          workload runs in this configuration or not, and each agent host runs those of the workloads it reaches, under an
          identity of its own: the `paseo` module those `running` in its configuration, an agent sandbox elsewhere those it
          has egress to. `enable` is the switch a configuration sets to keep a server from its agent hosts; `running` is a
          fact the workload module sets. Every reader takes only the entries that are enabled.
        '';
        default = { };
        type = types.attrsOf (
          types.submodule (
            { name, ... }:
            {
              options = {
                enable = mkOption {
                  description = "Whether the agent hosts of this configuration run the server.";
                  type = types.bool;
                  default = true;
                };
                running = mkOption {
                  description = "Whether the workload runs in this configuration.";
                  type = types.bool;
                };
                package = mkOption {
                  description = ''
                    The server, over stdio. It reaches the workload at `HOMELAB_MCP_URL` (`http://<address>:<port>`, with
                    no path), signs in as `HOMELAB_MCP_USER` where the workload trusts a user name, and reads each of
                    `secrets` from the environment variable of that name.
                  '';
                  type = types.package;
                };
                service = {
                  name = mkOption {
                    description = "The Service of the workload.";
                    type = types.str;
                    default = name;
                  };
                  namespace = mkOption {
                    description = "The namespace of the Service.";
                    type = types.str;
                    default = name;
                  };
                  port = mkOption {
                    description = "The port of the Service.";
                    type = types.port;
                  };
                };
                egress = mkOption {
                  description = "The egress policy that lets a pod reach the workload.";
                  type = types.str;
                  default = name;
                };
                secrets = mkOption {
                  description = ''
                    Credentials of the server, by the name of the environment variable it reads each from. Each agent host
                    has its own of a credential without `source`, so the workload can tell them apart and revoke one alone.
                  '';
                  type = types.attrsOf (
                    types.submodule {
                      options = {
                        description = mkOption {
                          description = "What the credential is and where to get one, for the prompt of setup-secrets.";
                          type = types.str;
                        };
                        source = mkOption {
                          description = ''
                            The setup-secrets source that already holds the credential in a configuration where the workload
                            runs. An agent host there takes the value from it and defines no source of its own.
                          '';
                          type = types.nullOr types.str;
                          default = null;
                        };
                      };
                    }
                  );
                  default = { };
                };
              };
            }
          )
        );
      };
    };
}
