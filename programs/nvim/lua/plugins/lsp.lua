return {
  "neovim/nvim-lspconfig",
  opts = {
    servers = {
      -- Installed and configured by programs/nixd.nix, not Mason.
      nixd = { mason = false },
    },
  },
}
