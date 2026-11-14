# Personal laptop.
{ lib, ... }:
{
  imports = [
    ../profiles/base.nix
    ../profiles/desktop.nix
    ../profiles/dev.nix
    ../programs/sops.nix
  ];

  # Release this machine was first installed with; don't bump it.
  home.stateVersion = "26.05";

  programs.git.settings.user.email = "matthias.eliasson@gmail.com";

  # Auto mode classifier context. It names personal repositories, so it stays
  # on this host instead of in programs/claude-code.nix. Switching replaces
  # the live lists with this file; after Claude Code changes them, re-export:
  #   jq .autoMode ~/.claude/settings.json > hosts/purple-auto-mode.json
  programs.claude-code.settings.autoMode = lib.importJSON ./purple-auto-mode.json;
}
