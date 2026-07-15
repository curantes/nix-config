{ pkgs, ... }: {
  programs.ghostty = {
    enable = true;
    enableBashIntegration = true;

    # IMPORTANT: We tell Nix not to install the Ghostty application package itself
    # to prevent OpenGL/GPU driver errors on Ubuntu.
    package = null;

    # FIX: Disables the background service since the package is null
    systemd.enable = false;

    # All config settings from https://ghostty.org/docs/config/reference
    settings = {
      theme = "Catppuccin Mocha"; # Or your favorite built-in theme
      font-size = 14;
      font-family = "UbuntuMono Nerd Font";
    };
  };
}
