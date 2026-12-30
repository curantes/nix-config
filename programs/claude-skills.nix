# Claude Code skill packs (pkgs/claude-skills): skills-only plugins built
# from pinned flake inputs, so an update arrives as a reviewable flake.lock
# diff and can't bring hooks or MCP servers along. Scripts a skill ships run
# through Bash, in the sandbox. Off by default; hosts opt in.
{
  config,
  lib,
  pkgs,
  claude-skill-sources,
  ...
}:
let
  cfg = config.nix-config.claude-code.skills;
  claude = config.programs.claude-code;
  # Built here rather than taken from the flake overlay, so the module works
  # in flakes that import it without applying the overlay.
  claudeSkills = pkgs.callPackage ../pkgs/claude-skills { sources = claude-skill-sources; };
in
{
  options.nix-config.claude-code.skills.enable = lib.mkEnableOption ''
    the Claude Code skill packs from pkgs/claude-skills (selected
    mattpocock-skills and Cloudflare's security-audit), installed as
    personal plugins'';

  # Each pack is one symlink to its directory in the store, so Claude Code
  # finds its skills inside the folder the plugin resolves to. Not
  # programs.claude-code.plugins: that links every top-level entry
  # separately, and Claude Code refuses a plugin's links that point outside
  # its folder ("Path escapes plugin directory"). checks/claude-plugins.nix
  # tests the installed layout.
  config = lib.mkIf (cfg.enable && claude.enable) {
    assertions = [
      {
        # Older versions only load plugins given with --plugin-dir.
        assertion = claude.package == null || lib.versionAtLeast (lib.getVersion claude.package) "2.1.157";
        message = "nix-config.claude-code.skills needs Claude Code 2.1.157 or later (personal plugins).";
      }
      {
        # A path links the whole skills directory, which would swallow these.
        assertion = !lib.hm.strings.isPathLike claude.skills;
        message = "nix-config.claude-code.skills can't be combined with programs.claude-code.skills set to a directory; use an attribute set.";
      }
      {
        assertion =
          lib.intersectLists claudeSkills.plugins (
            lib.attrNames (if builtins.isAttrs claude.skills then claude.skills else { })
            ++ lib.attrNames (if builtins.isAttrs claude.plugins then claude.plugins else { })
          ) == [ ];
        message = "programs.claude-code.skills or .plugins use a name of a pkgs/claude-skills pack (${lib.concatStringsSep ", " claudeSkills.plugins}).";
      }
    ];

    # For the security-audit scripts; they use no npm packages. Low priority,
    # so a home that installs its own Node keeps it. Node's fetch only uses
    # the sandbox's proxy, its one way to the network, when told to.
    home.packages = [ (lib.lowPrio pkgs.nodejs-slim) ];
    programs.claude-code.settings.env.NODE_USE_ENV_PROXY = "1";

    home.file = lib.listToAttrs (
      map (
        name:
        lib.nameValuePair "${claude.configDir}/skills/${name}" {
          source = "${claudeSkills}/${name}";
        }
      ) claudeSkills.plugins
    );
  };
}
