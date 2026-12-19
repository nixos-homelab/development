{ inputs, self, ... }:
{
  lib,
  config,
  ...
}:
let
  href = "https://${config.homelab.paseo-web.hostname}";
in
{
  imports = [
    inputs.homelab-shared.nixosModules.homepage-contract
    self.nixosModules.homepage
  ];
  config = lib.mkIf config.homelab.paseo-web.enable {
    homelab.homepage = {
      sections.Development.enable = lib.mkDefault true;
      services.Development.Paseo = {
        enable = lib.mkDefault true;
        # The icon of the web app itself
        icon = "${href}/pwa-icon-192.png";
        description = "Coding agents";
        inherit href;
      };
    };
  };
}
