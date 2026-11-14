{
  config,
  pkgs,
  flakeDir,
  ...
}:
{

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

      # lazy.nvim builds luarocks-based plugins with these
      lua5_1
      lua51Packages.luarocks

      # Basic LSPs and formatters
      lua-language-server
      stylua
      nil
      nixfmt
    ];
  };

  # Symlink to the checkout, not the store, so lazy.nvim can write its
  # lockfile and edits apply without a switch.
  xdg.configFile."nvim".source = config.lib.file.mkOutOfStoreSymlink "${flakeDir}/programs/nvim";
}
