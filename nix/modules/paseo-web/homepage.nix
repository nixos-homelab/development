{ inputs, self, ... }:
{
  lib,
  config,
  ...
}:
let
  cfg = config.homelab.homepage.integrations.paseo-web;
  href = "https://${config.homelab.paseo-web.hostname}";
in
{
  options.homelab.homepage.integrations.paseo-web = {
    enable = lib.mkOption {
      description = "integration of paseo-web with homepage";
      type = lib.types.bool;
      default = config.homelab.paseo-web.enable && config.homelab.homepage.enable;
      defaultText = lib.literalExpression "config.homelab.paseo-web.enable && config.homelab.homepage.enable";
    };
  };
  imports = [
    inputs.homelab-shared.nixosModules.homepage
    self.nixosModules.homepage
  ];
  config = lib.mkIf cfg.enable {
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
