# Shared by every host; username and host-specific modules come from
# mkHome in flake.nix.
{
  config,
  pkgs,
  ...
}:

{
  imports = [
    ./programs/shell.nix
    ./programs/gh.nix
    ./programs/git.nix
    ./programs/neovim.nix
    ./programs/ghostty.nix
    ./programs/gnome-shell.nix
    ./programs/starship.nix
    ./programs/claude-code.nix
    ./programs/catppuccin.nix
    ./programs/nh.nix
    ./programs/sbx.nix
  ];

  home.stateVersion = "26.05";

  # Core Packages for your environment
  home.packages = with pkgs; [
    # Encryption tools
    age
    sops

    # Clipboard support (Global)
    xclip
    wl-clipboard

    # Global CLI tools
    glow
    ast-grep
    ripgrep
    fd
    htop
    nixfmt
    ugrep
    trivy

    # Rust rewrites; findutils/diffutils shadow GNU find/xargs/diff/cmp,
    # coreutils binaries are prefixed (uutils-ls, ...) and don't
    uutils-coreutils
    uutils-findutils
    uutils-diffutils

    # Nerd Fonts
    nerd-fonts.ubuntu
    nerd-fonts.ubuntu-mono
  ];

  home.sessionPath = [
    "${config.home.homeDirectory}/.local/bin"
  ];

  fonts.fontconfig.enable = true;

  targets.genericLinux.enable = true;
  programs.home-manager.enable = true;
}
