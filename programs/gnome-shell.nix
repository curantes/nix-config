{ pkgs, ... }:
let
  extensions = with pkgs.gnomeExtensions; [ clipboard-indicator ];
in
{
  home.packages = extensions;

  # Not programs.gnome-shell: it needs a package per extension, so it
  # can't keep Ubuntu's preinstalled ones in enabled-extensions, and
  # this list replaces whatever is enabled at the moment.
  dconf.settings."org/gnome/shell" = {
    disable-user-extensions = false;
    enabled-extensions = [
      "ding@rastersoft.com"
      "ubuntu-dock@ubuntu.com"
      "tiling-assistant@ubuntu.com"
    ]
    ++ map (e: e.extensionUuid) extensions;
  };

  # Middle-click pastes the primary selection in GTK apps like Ghostty.
  dconf.settings."org/gnome/desktop/interface".gtk-enable-primary-paste = true;
}
