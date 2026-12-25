# cship: Starship-style statusline for Claude Code (not in nixpkgs yet).
# Renovate opens a PR with the new version (renovate.json) but can't compute
# the hashes. On its branch, run `nix build .#cship` twice: each run fails and
# prints the real value of one hash, first src's, then cargoHash.
{
  lib,
  rustPlatform,
  fetchCrate,
}:
rustPlatform.buildRustPackage rec {
  pname = "cship";
  version = "2.2.0";

  src = fetchCrate {
    inherit pname version;
    hash = "sha256-tQV9dzUZGxXAEaNLUR9NsLu+76BpI91Or3Pw7S/zMgU=";
  };

  cargoHash = "sha256-ibcaxgMD/rvx6T+wtdiL3WIXr9fUdVUkGfSxoIAzAQo=";

  # Tests expect a Claude Code environment / network.
  doCheck = false;

  meta = {
    description = "Beautiful, customizable statusline for Claude Code";
    homepage = "https://github.com/stephenleo/cship";
    license = lib.licenses.asl20;
    mainProgram = "cship";
  };
}
