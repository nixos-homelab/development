# Paseo from the `paseo` flake input: the daemon, the CLI and the browser build of the web app, which the daemon would
# serve as its web UI (lib/paseo/packages/server/dist/server/web-ui). Built on the nixpkgs of the machine, so the hash
# of the npm deps is the one fetchNpmDeps of this nixpkgs makes, which differs from upstream's nix/npm-deps.hash. Bump
# it with the input.
# Upstream's build skips install scripts (npmRebuildFlags), so the root postinstall never applies the patches in
# patches/ and the web app fails with React error #130 at its first render (getpaseo/paseo#7673). Applying them before
# the build fixes it; drop it once upstream's build runs the postinstall
{ inputs, pkgs }:
(pkgs.callPackage "${inputs.paseo}/nix/package.nix" {
  npmDepsHash = "sha256-m0ZCp6m2nqQfJt/W5F/YnnVK2NzWlI1cpDmLF2unjHA=";
}).overrideAttrs
  (old: {
    preBuild = (old.preBuild or "") + ''
      npm run postinstall
    '';
  })
