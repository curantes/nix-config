# sbx-nightly: tries a flake's next lock file update in a Docker sandbox (see
# sbx-nightly.sh). programs/sbx-nightly.nix sets the arguments and the timer.
# `nix build .#sbx-nightly.tests.bats` runs its tests on their own.
{
  lib,
  writeShellApplication,
  runCommand,
  bats,
  coreutils,
  curl,
  docker-sbx,
  findutils,
  git,
  gnugrep,
  gnused,
  libnotify,
  libsecret,
  util-linux,
  # HTTPS URL of a public repository, and the kits its sandbox is made from.
  repository ? "",
  workload ? "",
  kit ? "",
}:
let
  mkNightly =
    tools:
    writeShellApplication {
      name = "sbx-nightly";
      runtimeInputs = [
        coreutils
        findutils
        gnugrep
        gnused
        util-linux
      ]
      ++ tools;
      text =
        lib.replaceStrings
          [ "@repository@" "@workload@" "@kit@" "@guest@" ]
          [ repository workload kit "${./guest.sh}" ]
          (builtins.readFile ./sbx-nightly.sh);

      passthru.tests.bats =
        runCommand "sbx-nightly-tests"
          {
            nativeBuildInputs = [
              bats
              git
              util-linux
            ];
          }
          ''
            # Without the real sbx, curl, notify-send and secret-tool, which
            # would come before the tests' fakes on PATH.
            export SBX_NIGHTLY=${lib.getExe (mkNightly [ ])}
            bats --print-output-on-failure ${./tests.bats}
            touch $out
          '';

      meta = {
        description = "Tries a flake's next lock file update in a Docker sandbox";
        mainProgram = "sbx-nightly";
      };
    };
in
mkNightly [
  curl
  docker-sbx
  libnotify
  libsecret
]
