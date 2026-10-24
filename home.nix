{
  config,
  pkgs,
  inputs,
  ...
}:

{
  imports = [
    ./programs/shell.nix
    ./programs/gh.nix
    ./programs/git.nix
    ./programs/neovim.nix
    ./programs/ghostty.nix
    ./programs/starship.nix
    ./programs/claude-code.nix
    ./programs/catppuccin.nix
    ./programs/sops.nix
  ];

  home.username = "curantes";
  home.homeDirectory = "/home/curantes";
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
    lazygit
    ast-grep
    ripgrep
    fd
    htop
    nixfmt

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
