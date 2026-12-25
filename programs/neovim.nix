{
  config,
  pkgs,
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

      # Nix language server and formatter; Mason installs the Lua ones
      config.nix-config.nixd.package
      nixfmt
    ];
  };

  # With a checkout, symlink to it instead of the store, so lazy.nvim can
  # write its lockfile and edits apply without a switch. Without one the
  # config is read-only: plugins stay at the versions in lazy-lock.json.
  xdg.configFile."nvim".source =
    if config.nix-config.checkout != null then
      config.lib.file.mkOutOfStoreSymlink "${config.nix-config.checkout}/programs/nvim"
    else
      ./nvim;
}
