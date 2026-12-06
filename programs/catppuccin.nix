# Needs the catppuccin/nix module, which flake.nix adds to homeModules.base.
_: {
  # Themes every supported program that is enabled (bat, starship, ghostty,
  # delta, fzf, atuin, eza, lazygit, ...). Opt out per program with
  # catppuccin.<program>.enable = false.
  catppuccin = {
    enable = true;
    autoEnable = true;
    flavor = "mocha";
    accent = "mauve";

    # LazyVim manages its own plugins; its colorscheme is set in
    # programs/nvim/lua/plugins/colorscheme.lua instead.
    nvim.enable = false;
  };
}
