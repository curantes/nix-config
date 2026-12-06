{ config, lib, ... }:
{
  # Side-by-side diffs with syntax highlighting, for diff, show, log -p
  # and add -p.
  programs.delta = {
    enable = true;
    enableGitIntegration = true;
    options = {
      navigate = true; # n/N jump between files
      line-numbers = true;
      side-by-side = true;
    };
  };

  programs.git = {
    enable = true;

    # Commits and tags are signed with an SSH key once a host sets
    # signing.key (the .pub of a key in the agent, or of a FIDO key).
    # Claude Code commits unsigned (see programs/claude-code.nix); re-sign
    # those before pushing with `git resign <base>`.
    signing = {
      format = "ssh";
      signByDefault = lib.mkDefault (config.programs.git.signing.key != null);
    };

    settings = {
      # user.name comes from users/, user.email from hosts/ or from
      # ~/.config/git/config.local (see includes below).
      # Refuse to commit without an explicit user.email instead of guessing
      # one from user@hostname.
      user.useConfigOnly = true;

      init.defaultBranch = "main";

      # Keep history linear when pulling; stash and restore local changes
      # around a rebase, apply fixup!/squash! commits, and move stacked
      # branches along with the one being rebased.
      pull.rebase = true;
      rebase = {
        autoStash = true;
        autoSquash = true;
        updateRefs = true;
      };

      # `git push` on a new branch creates its upstream; annotated tags
      # reachable from pushed commits go along.
      push = {
        autoSetupRemote = true;
        followTags = true;
      };

      # Drop remote-tracking branches deleted upstream.
      fetch.prune = true;

      # Check objects for corruption when receiving and fetching.
      transfer.fsckObjects = true;

      # Clearer diffs and conflicts: histogram matches lines better than
      # myers, moved blocks get their own colour, and conflict markers
      # show the common ancestor.
      diff = {
        algorithm = "histogram";
        colorMoved = "plain";
        renames = true;
      };
      merge.conflictStyle = "zdiff3";

      # Remember conflict resolutions and replay them on the next rebase.
      rerere = {
        enabled = true;
        autoUpdate = true;
      };

      # Show the diff in the commit message editor.
      commit.verbose = true;

      branch.sort = "-committerdate";
      tag.sort = "version:refname";
      column.ui = "auto";
      help.autocorrect = "prompt";

      alias = {
        st = "status";
        co = "checkout";
        br = "branch";
        df = "diff";

        lg = "log --color --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset' --abbrev-commit";

        # Sign every commit after <base> again, e.g. `git resign origin/main`
        # before pushing commits Claude made unsigned. Authors and dates of
        # authorship are kept.
        resign = "rebase --force-rebase --gpg-sign";
      };
    };

    # Unmanaged, per-machine overrides that must stay out of this repo.
    # Git skips the file when it doesn't exist.
    includes = [ { path = "~/.config/git/config.local"; } ];

    ignores = [
      ".DS_Store"
      "*.swp"
      ".direnv/"
      "node_modules/"
      "dist/"
      # Claude Code per-user project settings
      ".claude/settings.local.json"
    ];
  };
}
