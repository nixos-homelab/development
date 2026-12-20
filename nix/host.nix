{ inputs, ... }:
{
  imports = [
    inputs.homelab-storage.nixosModules.postgresql
    inputs.homelab-development.nixosModules.paseo-relay
    inputs.homelab-development.nixosModules.paseo-web
  ];
  nixpkgs.config.allowUnfreePackages = [ "claude-code" ];
}
