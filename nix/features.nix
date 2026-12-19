{
  config,
  inputs,
  lib,
  self,
  ...
}:
{
  options.homelab.features = lib.mkOption {
    description = "NixOS modules of this flake, exported as `nixosModules`";
    type = lib.types.lazyAttrsOf (inputs.homelab-shared.lib.features.type self);
    default = { };
  };
  config.flake.nixosModules = config.homelab.features;
}
