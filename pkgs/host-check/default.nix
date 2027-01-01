# host-check: warns about the parts of a machine home-manager doesn't
# manage (see host-check.sh). programs/host-check.nix sets the arguments.
# `nix build .#host-check.tests.bats` runs its tests on their own.
{
  lib,
  writeShellApplication,
  runCommand,
  bats,
  coreutils,
  diffutils,
  findutils,
  gawk,
  git,
  gnugrep,
  jq,
  # Oldest Nix daemon that is fine, and the nix-config checkout, if any.
  nixVersion ? "",
  checkout ? "",
  # The AppArmor profile agy needs, if it is installed.
  agyProfile ? "",
}:
let
  # Not nix, systemctl, findmnt or lsblk: the machine's own are the ones to
  # ask.
  host-check = writeShellApplication {
    name = "host-check";
    runtimeInputs = [
      coreutils
      diffutils
      findutils
      gawk
      git
      gnugrep
      jq
    ];
    text = ''
      : "''${HOST_CHECK_NIX_VERSION=${nixVersion}}"
      : "''${HOST_CHECK_CHECKOUT=${checkout}}"
      : "''${HOST_CHECK_AGY_PROFILE=${agyProfile}}"
    ''
    + builtins.readFile ./host-check.sh;

    passthru.tests.bats =
      runCommand "host-check-tests"
        {
          nativeBuildInputs = [
            bats
            git
            jq
          ];
        }
        ''
          export HOST_CHECK=${lib.getExe host-check}
          bats --print-output-on-failure ${./tests.bats}
          touch $out
        '';

    meta = {
      description = "Warns about the parts of a machine home-manager doesn't manage";
      mainProgram = "host-check";
    };
  };
in
host-check
