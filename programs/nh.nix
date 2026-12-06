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
      ];
    };
  };
}
