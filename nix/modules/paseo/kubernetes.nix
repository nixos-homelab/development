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
    in
    {
      options.homelab.paseo.kubernetes.clusterRoles = lib.mkOption {
        description = ''
          ClusterRoles bound to the ServiceAccount `paseo` of the pod, for kubectl in the pod, which signs in with the
          token of that account. Empty: no ServiceAccount and no kubectl.
        '';
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "view" ];
      };
      config = lib.mkIf (cfg.enable && cfg.kubernetes.clusterRoles != [ ]) {
        homelab.paseo.imageContents = [ pkgs.kubectl ];
        homelab.kubernetes.submodules.instances.paseo = {
          args.serviceAccount = true;
          config.kubernetes.resources.clusterRoleBindings = lib.genAttrs' cfg.kubernetes.clusterRoles (
            role:
            lib.nameValuePair "paseo-${role}" {
              metadata.namespace = null;
              roleRef = {
                apiGroup = "rbac.authorization.k8s.io";
                kind = "ClusterRole";
                name = role;
              };
              subjects = [
                {
                  kind = "ServiceAccount";
                  name = "paseo";
                  namespace = "paseo";
                }
              ];
            }
          );
        };
      };
    };
}
