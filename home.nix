{
  config,
  pkgs,
  inputs,
  ...
}:

{
  imports = [
    ./programs/shell.nix
    ./programs/git.nix
    ./programs/neovim.nix
    ./programs/ghostty.nix
    ./programs/starship.nix
  ];

  home.username = "curantes";
  home.homeDirectory = "/home/curantes";
  home.stateVersion = "26.05";

  # Core Packages for your environment
  home.packages = with pkgs; [
    # Clipboard support (Global)
    xclip
    wl-clipboard

    # Global CLI tools
    glow
    lazygit
    ast-grep
    bat
    eza

    ripgrep
    fd
    htop
    nixfmt

    inputs.antigravity-nix.packages.${pkgs.stdenv.hostPlatform.system}.google-antigravity-cli
  ];

  home.sessionVariables = {
    EDITOR = "nvim";
  };

  targets.genericLinux.enable = true;
  programs.home-manager.enable = true;
}
