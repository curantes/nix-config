# agy-selftest: checks the live Antigravity CLI setup on this machine, the
# sandbox included (see selftest.sh). `nix build .#agy-selftest.tests.bats`
# runs its tests on their own.
{
  lib,
  writeShellApplication,
  runCommand,
  bats,
  coreutils,
  curl,
  git,
  gnugrep,
  jq,
}:
let
  # Runs inside agy's sandbox, so it carries its own PATH.
  probe = writeShellApplication {
    name = "agy-selftest-probe";
    runtimeInputs = [
      coreutils
      curl
      gnugrep
    ];
    # It reports failures instead of stopping at them.
    bashOptions = [ "nounset" ];
    text = builtins.readFile ./probe.sh;
  };

  selftest = writeShellApplication {
    name = "agy-selftest";
    # Not agy: the one on PATH is the one to test.
    runtimeInputs = [
      coreutils
      git
      gnugrep
      jq
    ];
    text = lib.replaceStrings [ "@probe@" ] [ (lib.getExe probe) ] (builtins.readFile ./selftest.sh);

    passthru.tests.bats =
      runCommand "agy-selftest-tests"
        {
          nativeBuildInputs = [
            bats
            jq
          ];
        }
        ''
          export SELFTEST=${lib.getExe selftest}
          bats --print-output-on-failure ${./tests.bats}
          touch $out
        '';

    meta = {
      description = "Checks the live Antigravity CLI setup, sandbox included";
      mainProgram = "agy-selftest";
    };
  };
in
selftest
