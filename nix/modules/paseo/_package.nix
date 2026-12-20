# Paseo from the `paseo` flake input: the daemon, the CLI and the browser build of the web app, which the daemon would
# serve as its web UI (lib/paseo/packages/server/dist/server/web-ui)
{ inputs, pkgs }:
pkgs.callPackage "${inputs.paseo}/nix/package.nix" { }
