{ inputs, self, ... }:
{
  lib,
  config,
  ...
}:
{
  imports = [
    inputs.homelab-shared.nixosModules.homepage-contract
    self.nixosModules.homepage
  ];
  config = lib.mkIf config.homelab.forgejo.enable {
    homelab.homepage = {
      sections.Development.enable = lib.mkDefault true;
      services.Development.Forgejo = {
        enable = lib.mkDefault true;
        icon = "forgejo.png";
        description = "Git forge";
        href = "https://forgejo.${config.homelab.workloads.domain}";
      };
    };
  };
}
