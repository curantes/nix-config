{ config, lib, ... }:
{
  # nh wraps home-manager switch with a build-progress view and a package diff
  # (nvd) before activation, and replaces nix-collect-garbage for cleanup.
  programs.nh = {
    enable = true;
    # The flake this machine switches from: a nix-config checkout, or a
    # flake that imports nix-config's homeModules. Also used by the
    # shell aliases (programs/shell.nix).
    homeFlake = lib.mkDefault "${config.xdg.configHome}/home-manager";

    # Weekly systemd user timer: drop old generations, then GC the store.
    clean = {
      enable = true;
      extraArgs = [
        "--keep-since"
        "7d"
        "--keep"
        "5"
        # Keep the dev shells nix-direnv caches. nh goes by the age of the
        # last reload, which is by hand (programs/shell.nix), so it would
        # drop the shells of projects in daily use too. The price: the cache
        # of a deleted or moved project stays until it is removed by hand.
        "--no-direnv"
      ];
    };
  };

  # nh runs `nix`, which the user manager of a non-NixOS machine doesn't
  # have on PATH: without this every run fails. home-manager's module sets
  # it for launchd only. Tested by checks/nh-clean.nix.
  systemd.user.services.nh-clean.Service.Environment = [
    "PATH=${lib.makeBinPath [ config.nix.package ]}"
  ];
}
