{ config, pkgs, ... }: {
  # ... your existing config (username, homeDirectory, etc.)

  programs.bash = {
    enable = true;
    enableCompletion = true;

    # Combined history settings
    historySize = 10000;
    historyFileSize = 100000;
    historyControl = [ "ignoreboth" ];

    # Your preferred aliases (combining all of them)
    shellAliases = {
      # Advanced Ubuntu alert alias (bash-specific)
      alert = "notify-send --urgency=low -i \"$([ $? = 0 ] && echo terminal || echo error)\" \"$(history|tail -n1|sed -e 's/^\\s*[0-9]\\+\\s*//;s/[;&|]\\s*alert$//')\"";
    };

    # Advanced Bash options from your current environment
    shellOptions = [
      "histappend"
      "checkwinsize"
      "extglob"
      "globstar"
      "checkjobs"
    ];

    # The default editor setting
    sessionVariables = {
      EDITOR = "nvim";
    };

    # Commands that run every time you open a new shell
    initExtra = ''
       # External tool integrations (Homebrew and Bluefin CLI)
       if [ -d "/home/linuxbrew/.linuxbrew" ]; then
         eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv bash)"
       fi

       if command -v bluefin-cli >/dev/null 2>&1; then
         eval "$(bluefin-cli init bash)"
       fi
    '';
  };

  programs.fzf = {
    enable = true;
    enableBashIntegration = true;
    historyWidget.bash.command = "";
  };

  programs.zoxide = {
    enable = true;
    enableBashIntegration = true;
  };

  programs.lesspipe.enable = true;

  programs.atuin = {
    enable = true;
    enableBashIntegration = true;

    # Prevents Atuin's background daemon/process from blocking
    # Home Manager when it tries to write the fresh configuration file.
    forceOverwriteSettings = true;

    # Put your custom Atuin settings here!
    # Options documentation: https://docs.atuin.sh/configuration/config/
    settings = {
      auto_sync = true;
      sync_frequency = "5m";
      sync_address = "https://api.atuin.sh";
      search_mode = "fuzzy"; # Options: "fuzzy", "prefix", "fulltext", "skimming"
      style = "compact"; # Options: "compact", "full"
      inline_height = 10; # Height of the Atuin UI window
    };
  };

  programs.carapace = {
    enable = true;
    enableBashIntegration = true;
  };

  home.shellAliases = {
    ll = "eza -la --icons";
    cat = "bat";
    g = "git";
    vim = "nvim";
    update = "sudo apt update && sudo apt upgrade -y";

    # Old Ubuntu defaults
    ls = "ls --color=auto";
    grep = "grep --color=auto";
    fgrep = "grep -F --color=auto";
    egrep = "grep -E --color=auto";
    la = "ls -A";
    l = "ls -CF";

    # --- Home Manager Workflow ---
    hms = "home-manager switch --flake ~/.config/home-manager/#ubuntu";
    hme = "nvim ~/.config/home-manager"; # Quick open config in Neovim from anywhere
    hml = "home-manager generations"; # List all your active/past generations

    # Compare changes between your last build and this build
    hm-diff = "nix store diff-closures /nix/var/nix/profiles/per-user/$USER/home-manager-*-link";

    # --- Nix Maintenance & Cleanup ---
    # Delete generations older than 7 days, then clean up orphaned Nix store files
    nix-clean = "nix-collect-garbage --delete-older-than 7d";
    # --- Nix Utility ---
    # Fast search for Nix packages
    nix-search = "nix search nixpkgs";

    # --- Nix Flake Management ---
    # Update all your flake inputs (dependencies) from anywhere
    nfu = "nix flake update --flake ~/.config/home-manager";
  };
}
