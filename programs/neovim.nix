{ config, pkgs, ... }: {

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;

    sideloadInitLua = true;

    extraPackages = with pkgs; [
      # LazyVim/Telescope core requirements
      git
      gnumake
      unzip
      gcc
      ripgrep
      fd
      fzf

      # Basic LSPs and formatters
      lua-language-server
      stylua
      nil
      nixfmt
    ];
  };

  xdg.configFile."nvim".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/.config/home-manager/programs/nvim";
}
