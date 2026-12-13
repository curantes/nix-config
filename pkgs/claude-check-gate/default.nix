# claude-check-gate: Claude Code hook that blocks finishing a session until
# the project's checks have run on its final working tree (see gate.sh).
# `nix build .#claude-check-gate.tests.bats` runs its tests on their own.
{
  lib,
  writeShellApplication,
  runCommand,
  bats,
  coreutils,
  findutils,
  git,
  gnugrep,
  jq,
  util-linux,
}:
let
  gate = writeShellApplication {
    name = "claude-check-gate";
    runtimeInputs = [
      coreutils
      findutils
      git
      gnugrep
      jq
      util-linux # flock
    ];
    text = builtins.readFile ./gate.sh;

    passthru.tests.bats =
      runCommand "claude-check-gate-tests"
        {
          nativeBuildInputs = [
            bats
            git
            jq
          ];
        }
        ''
          export HOME=$TMPDIR GATE=${lib.getExe gate}
          bats --print-output-on-failure ${./tests.bats}
          touch $out
        '';

    meta = {
      description = "Claude Code hook that blocks finishing until the project's checks ran";
      mainProgram = "claude-check-gate";
    };
  };
in
gate
