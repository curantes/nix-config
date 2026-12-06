# Global git leak guard. In repos whose remote matches guardedRemotes (the
# public ones), gitleaks checks staged changes, commit messages and every
# pushed commit against a private denylist; then the repo's own
# .git/hooks/<name> runs, which a global core.hooksPath would otherwise skip.
#
# The denylist is ~/.config/git/leak-denylist.toml: unmanaged and outside this
# flake, so the names it protects are never committed anywhere. Without it,
# guarded repos refuse commits and pushes (fail closed).
# Opt a single repo out with: git config leakguard.enabled false
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.leak-guard;

  hook = pkgs.writeShellScript "leak-guard-hook" (
    builtins.replaceStrings [ "@gitleaks@" ] [ "${pkgs.gitleaks}/bin/gitleaks" ] (
      builtins.readFile ./leak-guard-hook.sh
    )
  );

  # Client-side hooks that get chained to .git/hooks. reference-transaction
  # and fsmonitor-watchman are left out: they run constantly, and a wrapper
  # would slow every git command down.
  hookNames = [
    "applypatch-msg"
    "pre-applypatch"
    "post-applypatch"
    "pre-commit"
    "pre-merge-commit"
    "prepare-commit-msg"
    "commit-msg"
    "post-commit"
    "pre-rebase"
    "post-checkout"
    "post-merge"
    "post-rewrite"
    "pre-push"
    "pre-auto-gc"
  ];
in
{
  options.programs.leak-guard = {
    enable = lib.mkEnableOption "the global gitleaks hook for public remotes";

    guardedRemotes = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [
        "git@github.com:octocat/**"
        "https://github.com/octocat/**"
      ];
      description = ''
        Remote URL patterns of public repositories, as used by git's
        `includeIf "hasconfig:remote.*.url:<pattern>"` (git >= 2.36).
        List both the SSH and HTTPS form.
      '';
    };

    requireSignedPush = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Refuse to push commits to guarded remotes unless git verifies their
        signature (`%G?` is `G`), e.g. commits Claude made unsigned that
        haven't been re-signed yet. Verifying SSH signatures needs
        programs.git.signing.allowedSigners.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.requireSignedPush -> config.programs.git.signing.allowedSigners != "";
        message = ''
          programs.leak-guard.requireSignedPush needs
          programs.git.signing.allowedSigners: without it git reports every
          SSH-signed commit as unsigned.
        '';
      }
    ];

    home.packages = [ pkgs.gitleaks ];

    programs.git = {
      settings.core.hooksPath = "${config.xdg.configHome}/git/hooks";
      includes = map (url: {
        condition = "hasconfig:remote.*.url:${url}";
        contents.leakguard = {
          enabled = true;
          requireSigned = cfg.requireSignedPush;
        };
      }) cfg.guardedRemotes;
    };

    xdg.configFile = lib.listToAttrs (
      map (name: lib.nameValuePair "git/hooks/${name}" { source = hook; }) hookNames
    );
  };
}
