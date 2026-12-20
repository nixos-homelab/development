{ inputs, ... }:
{
  imports = [
    inputs.homelab-development.nixosModules.paseo
    inputs.homelab-development.nixosModules.paseo-relay
    inputs.homelab-development.nixosModules.paseo-web
  ];
  nixpkgs.config.allowUnfreePackages = [ "claude-code" ];
}
