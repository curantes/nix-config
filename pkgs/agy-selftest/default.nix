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
  findutils,
  git,
  gnugrep,
  jq,
  # Baseline permissions.allow list from programs/antigravity.nix so
  # agy-selftest can detect drift from live /permissions or "Always Allow" edits.
  baselineAllow ? null,
}:
let
  # Runs inside agy's sandbox, so it carries its own PATH.
  probe = writeShellApplication {
    name = "agy-selftest-probe";
    runtimeInputs = [
      coreutils
      curl
      findutils
      gnugrep
    ];
    # It reports failures instead of stopping at them.
    bashOptions = [ "nounset" ];
    text = builtins.readFile ./probe.sh;
  };

  selftestWith =
    allow:
    writeShellApplication {
      name = "agy-selftest";
      # Not agy: the one on PATH is the one to test.
      runtimeInputs = [
        coreutils
        findutils
        git
        gnugrep
        jq
      ];
      text =
        lib.replaceStrings
          [
            "@probe@"
            "@baselineAllow@"
          ]
          [
            (lib.getExe probe)
            (lib.escapeShellArg (builtins.toJSON allow))
          ]
          (builtins.readFile ./selftest.sh);
      meta = {
        description = "Checks the live Antigravity CLI setup, sandbox included";
        mainProgram = "agy-selftest";
      };
    };

  selftest = (selftestWith baselineAllow).overrideAttrs (old: {
    passthru = old.passthru or { } // {
      tests.bats =
        runCommand "agy-selftest-tests"
          {
            nativeBuildInputs = [
              bats
              jq
            ];
          }
          ''
            export SELFTEST=${lib.getExe (selftestWith null)}
            export SELFTEST_BASELINE=${
              lib.getExe (selftestWith [
                "command(gh pr list)"
                "read_file(/nix/store)"
              ])
            }
            bats --print-output-on-failure ${./tests.bats}
            touch $out
          '';
    };
  });
in
selftest
