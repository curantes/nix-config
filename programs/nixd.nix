# nixd, the Nix language server for Neovim, Zed and Claude Code.
{
  lib,
  pkgs,
  # nixpkgs and home-manager, from flake.nix.
  pinned-sources,
  ...
}:
let
  # nixd evaluates these outside any sandbox whenever an editor starts it,
  # so they only use the pinned sources in the store: agents can write to
  # the checkout, and its flake must not run before the changes are read.
  # The price is that options of other modules (catppuccin, nix-config)
  # aren't completed.
  nixpkgs = "import ${pinned-sources.nixpkgs} { config.allowUnfree = true; }";
  options = ''
    (import ${pinned-sources.home-manager}/modules {
      pkgs = ${nixpkgs};
      configuration.home = {
        username = "user";
        homeDirectory = "/home/user";
        stateVersion = "26.05";
      };
    }).options
  '';
in
{
  options.nix-config.nixd.package = lib.mkOption {
    type = lib.types.package;
    readOnly = true;
    description = ''
      nixd that completes nixpkgs packages and home-manager options. Its
      own defaults need `<nixpkgs>`, which isn't set up here, and complete
      NixOS options. Set as arguments, so every editor gets them without
      configuration of its own.
    '';
  };

  config.nix-config.nixd.package = pkgs.writeShellScriptBin "nixd" ''
    exec ${lib.getExe pkgs.nixd} ${
      lib.escapeShellArgs [
        "--nixpkgs-expr=${nixpkgs}"
        # nixd's name for its default option set; here home-manager's.
        "--nixos-options-expr=${options}"
      ]
    } "$@"
  '';
}
