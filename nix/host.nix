{ inputs, lib, ... }:
{
  imports = [
    inputs.homelab-storage.nixosModules.postgresql
    inputs.homelab-development.nixosModules.paseo-relay
    inputs.homelab-development.nixosModules.paseo-web
  ];
  nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "claude-code";
}
