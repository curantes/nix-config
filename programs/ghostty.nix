{ config, ... }:
{
  # The package's D-Bus activation file hands off to the systemd unit
  # disabled below, so launching from the GNOME dock fails with "Unit
  # app-com.mitchellh.ghostty.service not found". Shadow it with one
  # that lets D-Bus spawn Ghostty directly.
  xdg.dataFile."dbus-1/services/com.mitchellh.ghostty.service".text = ''
    [D-BUS Service]
    Name=com.mitchellh.ghostty
    Exec=${config.programs.ghostty.package}/bin/ghostty --gtk-single-instance=true --initial-window=false
  '';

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
