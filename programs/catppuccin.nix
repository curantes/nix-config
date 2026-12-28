# Needs the catppuccin/nix module, which flake.nix adds to homeModules.base.
_: {
  # Themes every supported program that is enabled (bat, starship, ghostty,
  # delta, fzf, atuin, eza, ...). Opt out per program with
  # catppuccin.<program>.enable = false.
  catppuccin = {
    enable = true;
    # The default, but catppuccin/nix warns until it is set: `enable` will
    # stop turning the themes on by itself.
    autoEnable = true;
    flavor = "mocha";
    accent = "mauve";

    # LazyVim manages its own plugins; its colorscheme is set in
    # programs/nvim/lua/plugins/colorscheme.lua instead.
    nvim.enable = false;
  };
}
