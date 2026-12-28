_: {
  # Runs as a systemd user service, started over D-Bus. A switch keeps the
  # running instance (X-SwitchMethod=keep-old in home-manager's module), so
  # windows stay open and an update applies the next time Ghostty starts.
  programs.ghostty = {
    enable = true;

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

      # Remote hosts rarely know xterm-ghostty: `ssh` installs its terminfo
      # there on the first connection, or falls back to xterm-256color.
      shell-integration-features = "ssh-env,ssh-terminfo";
    };
  };
}
