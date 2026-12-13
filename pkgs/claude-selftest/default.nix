# claude-selftest: checks the live Claude Code setup on this machine, the
# sandbox included (see selftest.sh). `nix build .#claude-selftest.tests.bats`
# runs its tests on their own.
{
  lib,
  writeShellApplication,
  runCommand,
  bats,
  coreutils,
  curl,
  findutils,
  gawk,
  git,
  gnugrep,
  jq,
}:
let
  # Runs inside Claude Code's sandbox, so it carries its own PATH.
  probe = writeShellApplication {
    name = "claude-selftest-probe";
    runtimeInputs = [
      coreutils
      curl
      findutils
      git
    ];
    text = builtins.readFile ./probe.sh;
  };

  selftest = writeShellApplication {
    name = "claude-selftest";
    # Not claude: the one on PATH is the one to test.
    runtimeInputs = [
      coreutils
      findutils
      gawk
      git
      gnugrep
      jq
    ];
    text = lib.replaceStrings [ "@probe@" ] [ (lib.getExe probe) ] (builtins.readFile ./selftest.sh);

    passthru = {
      inherit probe;
      tests.bats =
        runCommand "claude-selftest-tests"
          {
            nativeBuildInputs = [
              bats
              git
              jq
            ];
          }
          ''
            export SELFTEST=${lib.getExe selftest} PROBE=${lib.getExe probe}
            bats --print-output-on-failure ${./tests.bats}
            touch $out
          '';
    };

    meta = {
      description = "Checks the live Claude Code setup, sandbox included";
      mainProgram = "claude-selftest";
    };
  };
in
selftest
