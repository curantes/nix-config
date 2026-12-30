# Nightly job that tries the next flake.lock update of a public repository in
# a Docker sandbox (pkgs/sbx-nightly). Off by default; hosts opt in.
{
  config,
  lib,
  pkgs,
  sbx-config,
  ...
}:
let
  cfg = config.nix-config.sbx-nightly;

  # The kits sbx-claude creates sandboxes from, pinned there by digest.
  sbx-claude = lib.splitString "\n" (builtins.readFile "${sbx-config}/bin/sbx-claude");
  pin =
    name:
    lib.removePrefix "${name}=" (
      lib.findFirst (lib.hasPrefix "${name}=")
        (throw "sbx-nightly: no ${name} in sbx-config's sbx-claude")
        sbx-claude
    );

  # Built here rather than taken from the flake overlay, so the module works
  # in flakes that import it without applying the overlay.
  sbx-nightly = pkgs.callPackage ../pkgs/sbx-nightly {
    inherit (cfg) repository;
    workload = pin "workload_pin";
    kit = pin "kit_pin";
  };
in
{
  options.nix-config.sbx-nightly = {
    enable = lib.mkEnableOption "the nightly flake.lock update check in a Docker sandbox";
    repository = lib.mkOption {
      type = lib.types.strMatching "https://.+";
      example = "https://github.com/user/repo";
      description = "Public repository to check, cloned without credentials.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ sbx-nightly ];

    systemd.user = {
      services.sbx-nightly = {
        Unit = {
          Description = "Try the next flake.lock update in a Docker sandbox";
          # On battery the night is skipped, not made up for later.
          ConditionACPower = true;
        };
        Service = {
          Type = "oneshot";
          ExecStart = lib.getExe sbx-nightly;
          # More than the script's own limits for its steps together.
          TimeoutStartSec = "5h";
          # The job may be what starts the sbx daemon, which other sandboxes
          # then use too: don't kill that with it.
          KillMode = "process";
        };
      };
      timers.sbx-nightly = {
        Unit.Description = "Try the next flake.lock update every night";
        Timer = {
          OnCalendar = "03:00";
          # Catch up after a night the machine was off.
          Persistent = true;
        };
        Install.WantedBy = [ "timers.target" ];
      };
    };
  };
}
