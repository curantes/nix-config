_: {
  programs.ghostty = {
    enable = true;
    enableBashIntegration = true;

    # Run as a plain process: as a systemd user service, every
    # `home-manager switch` stopped the service and closed all windows.
    systemd.enable = false;

    # The nixpkgs package finds the host's OpenGL drivers through
    # targets.genericLinux.gpu (on by default with genericLinux), see
    # https://ghostty.org/docs/install/binary#nix

    # All config settings from https://ghostty.org/docs/config/reference
    settings = {
      font-size = 14;
      font-family = "UbuntuMono Nerd Font";

      # Copy selections to both the primary selection and the system
      # clipboard; middle-click pastes the primary selection.
      copy-on-select = "clipboard";
    };
  };
}
