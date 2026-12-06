# Paseo from the `paseo` flake input: the daemon, the CLI and the browser build of the web app, which the daemon would
# serve as its web UI (lib/paseo/packages/server/dist/server/web-ui). Built on the nixpkgs of the machine, so the hash
# of the npm deps is the one fetchNpmDeps of this nixpkgs makes, which differs from upstream's nix/npm-deps.hash. Bump
# it with the input
{ inputs, pkgs }:
pkgs.callPackage "${inputs.paseo}/nix/package.nix" {
  npmDepsHash = "sha256-m0ZCp6m2nqQfJt/W5F/YnnVK2NzWlI1cpDmLF2unjHA=";
}
