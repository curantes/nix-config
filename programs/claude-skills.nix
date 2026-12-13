# Claude Code skill packs (pkgs/claude-skills): Markdown-only plugins built
# from pinned flake inputs, so an update arrives as a reviewable flake.lock
# diff and can't bring hooks or MCP servers along. Off by default; hosts
# opt in.
{
  config,
  lib,
  pkgs,
  claude-skill-sources,
  ...
}:
let
  cfg = config.nix-config.claude-code.skills;
  # Built here rather than taken from the flake overlay, so the module works
  # in flakes that import it without applying the overlay.
  claudeSkills = pkgs.callPackage ../pkgs/claude-skills { sources = claude-skill-sources; };
in
{
  options.nix-config.claude-code.skills.enable = lib.mkEnableOption ''
    the Claude Code skill packs from pkgs/claude-skills (mattpocock-skills
    and selected superpowers skills), installed as personal plugins'';

  config = lib.mkIf cfg.enable {
    programs.claude-code.plugins = lib.genAttrs claudeSkills.plugins (name: "${claudeSkills}/${name}");
  };
}
