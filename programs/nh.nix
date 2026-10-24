{ config, ... }:
{
  # nh wraps home-manager switch with a build-progress view and a package diff
  # (nvd) before activation, and replaces nix-collect-garbage for cleanup.
  programs.nh = {
    enable = true;
    homeFlake = "${config.home.homeDirectory}/.config/home-manager";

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
