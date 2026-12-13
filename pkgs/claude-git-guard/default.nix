# claude-git-guard: Claude Code PreToolUse hook that only lets the git
# commands that run outside the sandbox (push, pull, fetch) run as plain
# commands in the project repository (see guard.sh).
# `nix build .#claude-git-guard.tests.bats` runs its tests on their own.
{
  lib,
  writeShellApplication,
  runCommand,
  bats,
  coreutils,
  findutils,
  git,
  gnugrep,
  gnused,
  jq,
}:
let
  guard = writeShellApplication {
    name = "claude-git-guard";
    runtimeInputs = [
      coreutils
      findutils
      git
      gnugrep
      gnused
      jq
    ];
    text = builtins.readFile ./guard.sh;

    passthru.tests.bats =
      runCommand "claude-git-guard-tests"
        {
          nativeBuildInputs = [
            bats
            git
            jq
          ];
        }
        ''
          export HOME=$TMPDIR GUARD=${lib.getExe guard}
          bats --print-output-on-failure ${./tests.bats}
          touch $out
        '';

    meta = {
      description = "Claude Code hook that keeps unsandboxed git push/pull/fetch to the project repository";
      mainProgram = "claude-git-guard";
    };
  };
in
guard
