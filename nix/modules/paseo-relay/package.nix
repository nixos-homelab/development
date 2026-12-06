# The relay at a pinned commit: its README warns that its internal protocols may change without notice, so a bump is a
# deliberate change here, built with the Erlang and Elixir of its .tool-versions
{
  lib,
  beam,
  fetchFromGitHub,
}:
let
  beamPackages = beam.packages.erlang_29.overrideScope (_: prev: { elixir = prev.elixir_1_20; });
  pname = "paseo-relay";
  version = "0.1.0-unstable-2026-11-25";
  src = fetchFromGitHub {
    owner = "getpaseo";
    repo = "paseo-relay";
    rev = "74de39d0498525436fababc49868ddebac6f8d2e";
    hash = "sha256-jO64WBR2PqPAYDQ1TUZEsLoIz9H7gIeQx5vZfIYeyhU=";
  };
in
beamPackages.mixRelease {
  inherit
    pname
    version
    src
    ;
  mixFodDeps = beamPackages.fetchMixDeps {
    pname = "${pname}-deps";
    inherit version src;
    hash = "sha256-0NBgnkUrIIer1bpoAjQFB7B7hJV3mctgavcmbYaIMbs=";
  };
  meta = {
    description = "Self-hostable WebSocket relay for Paseo";
    homepage = "https://github.com/getpaseo/paseo-relay";
    license = lib.licenses.asl20;
    mainProgram = "paseo_relay";
  };
}
