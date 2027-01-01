# The `agy` command (agy.sh) around nixpkgs' Antigravity CLI, and the AppArmor
# profile agy's sandbox needs on Ubuntu.
# `nix build .#agy-guard.tests.bats` runs the tests on their own.
{
  lib,
  writeShellApplication,
  runCommand,
  antigravity-cli,
  bats,
  coreutils,
  findutils,
  git,
  jq,
}:
let
  agyWith =
    real:
    writeShellApplication {
      name = "agy";
      runtimeInputs = [
        coreutils
        findutils
        jq
      ];
      text = lib.replaceStrings [ "@agy@" ] [ real ] (builtins.readFile ./agy.sh);
    };
in
(agyWith (lib.getExe antigravity-cli)).overrideAttrs (old: {
  passthru = old.passthru or { } // {
    apparmorProfile = ./agy.apparmor;
    tests.bats =
      runCommand "agy-guard-tests"
        {
          nativeBuildInputs = [
            bats
            git
            jq
          ];
        }
        ''
          export AGY=${lib.getExe (agyWith "fake-agy")}
          bats --print-output-on-failure ${./tests.bats}
          touch $out
        '';
  };
  meta = old.meta // {
    description = "Antigravity CLI that only starts sandboxed";
    platforms = lib.platforms.linux;
  };
})
