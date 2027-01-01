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
  # The permissions.allow and .deny lists declared in programs/antigravity.nix,
  # to detect drift from live /permissions or "Always Allow" edits.
  baselineAllow ? null,
  baselineDeny ? [ ],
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
    allow: deny:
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
            "@baselineDeny@"
          ]
          [
            (lib.getExe probe)
            (lib.escapeShellArg (builtins.toJSON allow))
            (lib.escapeShellArg (builtins.toJSON deny))
          ]
          (builtins.readFile ./selftest.sh);
      meta = {
        description = "Checks the live Antigravity CLI setup, sandbox included";
        mainProgram = "agy-selftest";
      };
    };

  selftest = (selftestWith baselineAllow baselineDeny).overrideAttrs (old: {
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
            export SELFTEST=${lib.getExe (selftestWith null [ ])}
            export SELFTEST_BASELINE=${
              lib.getExe (
                selftestWith
                  [
                    "command(gh pr list)"
                    "command(just check)"
                    "read_file(/nix/store)"
                  ]
                  [ "command(git push)" ]
              )
            }
            bats --print-output-on-failure ${./tests.bats}
            touch $out
          '';
    };
  });
in
selftest
