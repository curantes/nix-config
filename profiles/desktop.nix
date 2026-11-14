# Machines with a graphical GNOME session: terminal, editor, shell
# extensions, fonts and clipboard tools.
{ pkgs, ... }:
{
  imports = [
    ../programs/ghostty.nix
    ../programs/gnome-shell.nix
    ../programs/zed.nix
  ];

  home.packages = with pkgs; [
    # Clipboard support
    xclip
    wl-clipboard

    # Nerd Fonts
    nerd-fonts.ubuntu
    nerd-fonts.ubuntu-mono
  ];

  fonts.fontconfig.enable = true;
}
