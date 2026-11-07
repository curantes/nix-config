_: {
  # 1. Ultra-modern, beautiful diff engine (Delta)
  programs.delta = {
    enable = true;
    enableGitIntegration = true;
    options = {
      navigate = true; # Use n and N to move between diff sections
      line-numbers = true;
      side-by-side = true; # Beautiful dual-pane side-by-side diffs
    };
  };

  # 2. Advanced Git Configuration
  programs.git = {
    enable = true;

    # Modern settings structure (replaces the older extraConfig style)
    settings = {
      # user.email is set per host in hosts/
      user.name = "Matthias Eliasson";
      # Refuse to commit without an explicit user.email instead of guessing
      # one from user@hostname.
      user.useConfigOnly = true;

      init = {
        defaultBranch = "main";
      };

      pull = {
        rebase = true; # Keeps history linear and clean when pulling
      };

      push = {
        # SENSATIONAL setting: automatically sets up the remote branch on push
        # so you can just type 'git push' on a brand new branch!
        autoSetupRemote = true;
      };

      alias = {
        st = "status";
        co = "checkout";
        br = "branch";
        df = "diff";

        # A gorgeous, readable commit history graph (highly readable!)
        lg = "log --color --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset' --abbrev-commit";
      };
    };

    # Smart global ignore list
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
