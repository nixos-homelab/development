# The MCP servers the workloads declare, for the agents of the daemon, signed in as `paseo`
{ inputs, ... }:
{
  homelab.features.paseo =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      cfg = config.homelab.paseo;
      hllib = inputs.homelab-shared.lib;
      servers = lib.filterAttrs (_: s: s.enable && s.running) config.homelab.mcp.servers;
      secrets = lib.concatMapAttrs (_: s: s.secrets) servers;
    in
    {
      config = lib.mkIf cfg.enable {
        homelab.kubernetes.submodules.instances.paseo.args.allowEgress = lib.mapAttrsToList (
          _: s: s.egress
        ) servers;
        homelab.paseo = {
          imageContents = lib.mapAttrsToList (_: s: s.package) servers;
          mcpServers = lib.mapAttrs (_: s: {
            command = lib.getExe s.package;
            env = {
              HOMELAB_MCP_URL = "http://${s.service.name}.${s.service.namespace}:${toString s.service.port}";
              HOMELAB_MCP_USER = "paseo";
            };
          }) servers;
          environmentSecrets = lib.mapAttrs (
            name: secret: if secret.source == null then name else secret.source
          ) secrets;
        };
        setup-secrets.sources = lib.mapAttrs' (
          name: secret:
          lib.nameValuePair name (
            hllib.setup-secrets.kubeSecretSource pkgs {
              description = "${secret.description}, for the Paseo daemon";
              namespace = "paseo";
              name = "paseo-env";
              field = name;
              test = "echo test-${name}";
            }
          )
        ) (lib.filterAttrs (_: secret: secret.source == null) secrets);
      };
    };
}
