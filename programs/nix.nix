# Nix client settings, and where this repo is checked out (if at all).
{
  config,
  lib,
  pkgs,
  # nixpkgs and home-manager, from flake.nix.
  pinned-sources,
  ...
}:
let
  # `<nixpkgs>` and `nix-shell -p` use the registry entry below.
  nixPath = "nixpkgs=flake:nixpkgs";
in
{
  options.nix-config.checkout = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = lib.literalExpression ''"''${config.xdg.configHome}/home-manager"'';
    description = ''
      Absolute path of a writable nix-config checkout on this machine.
      Modules that keep files editable link to it instead of the store
      (e.g. ~/.config/nvim, so lazy.nvim can update its lockfile). Leave
      null on machines that only consume nix-config as a flake input.
    '';
  };

  config = {
    # Writes ~/.config/nix/nix.conf; the package is only used to validate it.
    nix.package = pkgs.nix;
    nix.settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      # use-xdg-base-directories stays off: it moves ~/.nix-profile, which
      # the multi-user installer's shell profile and nix-daemon expect.
    };

    # `nixpkgs` on the command line (`nix build nixpkgs#hello`) is the one
    # this configuration is built from, not whatever nixos-unstable is today.
    nix.registry.nixpkgs.flake = pinned-sources.nixpkgs;

    # Channels aren't used. The second line replaces the channel path that
    # targets.genericLinux sets for the graphical session.
    nix.nixPath = [ nixPath ];
    nix.keepOldNixPath = false;
    systemd.user.sessionVariables.NIX_PATH = lib.mkForce nixPath;
  };
}
