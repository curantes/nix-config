-- Mason would download language servers and formatters that no lock file pins,
-- and put them before the ones programs/neovim.nix installs.
return {
  { "mason-org/mason.nvim", enabled = false },
  { "mason-org/mason-lspconfig.nvim", enabled = false },
}
