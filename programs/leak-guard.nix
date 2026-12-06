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
  # includeIf "hasconfig:remote.*.url:<pattern>" patterns (git >= 2.36).
  guardedRemotes = [
    "git@github.com:curantes/**"
    "https://github.com/curantes/**"
  ];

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
  programs.git = {
    settings.core.hooksPath = "${config.xdg.configHome}/git/hooks";
    includes = map (url: {
      condition = "hasconfig:remote.*.url:${url}";
      contents.leakguard.enabled = true;
    }) guardedRemotes;
  };

  xdg.configFile = lib.listToAttrs (
    map (name: lib.nameValuePair "git/hooks/${name}" { source = hook; }) hookNames
  );
}
