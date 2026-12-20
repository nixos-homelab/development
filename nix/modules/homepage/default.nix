{ inputs, ... }:
{
  homelab.features.homepage = inputs.homelab-shared.lib.homepage.section "Development";
}
