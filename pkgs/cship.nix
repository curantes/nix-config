# cship: Starship-style statusline for Claude Code (not in nixpkgs yet).
# Bump: change version, set both hashes to lib.fakeHash, rebuild and copy the real ones.
{
  lib,
  rustPlatform,
  fetchCrate,
}:
rustPlatform.buildRustPackage rec {
  pname = "cship";
  version = "1.8.3";

  src = fetchCrate {
    inherit pname version;
    hash = "sha256-1ZKsnf4MdPjjCYDtempmm+cl9IiUj/A1f5Hvy/FLrnA=";
  };

  cargoHash = "sha256-X9V/oAe7HdhLdF9YCVzzfPyKpV76o1Hrq6Tph5dpUn0=";

  # Tests expect a Claude Code environment / network.
  doCheck = false;

  meta = {
    description = "Beautiful, customizable statusline for Claude Code";
    homepage = "https://github.com/stephenleo/cship";
    license = lib.licenses.asl20;
    mainProgram = "cship";
  };
}
