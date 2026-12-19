{ inputs, ... }:
{
  homelab.features.homepage =
    {
      lib,
      ...
    }:
    let
      hllib = inputs.homelab-shared.lib;
    in
    {
      imports = [ inputs.homelab-shared.nixosModules.homepage-contract ];
      options.homelab.homepage.sections.Development = lib.mkOption {
        description = "Layout of the development section";
        type = hllib.homepage.sectionOption;
      };
    };
}
