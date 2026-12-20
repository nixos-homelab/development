{ inputs, ... }:
{
  imports = [
    inputs.homelab-development.nixosModules.forgejo
    inputs.homelab-storage.nixosModules.postgresql
  ];
}
