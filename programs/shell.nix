{ config, lib, ... }:
let
  flakeDir = config.programs.nh.homeFlake;
in
{
  programs.bash = {
    enable = true;
    enableCompletion = true;

    # Combined history settings
    historySize = 10000;
    historyFileSize = 100000;
    historyControl = [ "ignoreboth" ];

    # Advanced Bash options from your current environment
    shellOptions = [
      "histappend"
      "checkwinsize"
      "extglob"
      "globstar"
      "checkjobs"
    ];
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

    # Options documentation: https://docs.atuin.sh/configuration/config/
    settings = {
      # History stays on the machine unless a host opts in (hosts/purple.nix).
      auto_sync = lib.mkDefault false;
      search_mode = "fuzzy"; # Options: "fuzzy", "prefix", "fulltext", "skimming"
      style = "compact"; # Options: "compact", "full"
      inline_height = 10; # Height of the Atuin UI window
    };
  };

  programs.carapace = {
    enable = true;
    enableBashIntegration = true;
  };

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true; # Enables fast, cached nix-shell loads
    enableBashIntegration = true; # Automatically hooks into Bash
  };

  programs.bat.enable = true;

  # Enabled as a program (not home.packages) so catppuccin themes it.
  programs.lazygit.enable = true;

  programs.eza = {
    enable = true;
    enableBashIntegration = true;
    icons = "auto";
    git = true;
  };

  home.shellAliases = {
    ll = "eza -la --icons";
    cat = "bat";
    g = "git";
    update = "sudo apt update && sudo apt upgrade -y";
    alert = "notify-send --urgency=low -i \"$([ $? = 0 ] && echo terminal || echo error)\" \"$(history|tail -n1|sed -e 's/^\\s*[0-9]\\+\\s*//;s/[;&|]\\s*alert$//')\"";

    # Previously set by bluefin-cli (ls = eza comes from programs.eza)
    grep = "ug";
    fgrep = "ug -F";
    egrep = "ug -E";
    la = "ls -A";
    l = "ls -CF";

    # --- Home Manager Workflow ---
    # nh shows the package diff and asks before activating; the flake comes
    # from NH_HOME_FLAKE (programs/nh.nix).
    hms = "nh home switch --ask";
    hme = "nvim ${flakeDir}"; # Quick open config in Neovim from anywhere
    hml = "home-manager generations"; # List all your active/past generations

    # --- Nix Maintenance & Cleanup ---
    # Manual run of the weekly nh-clean timer (programs/nh.nix)
    nix-clean = "nh clean user --keep-since 7d --keep 5";
    # --- Nix Utility ---
    # Fast search for Nix packages
    nix-search = "nix search nixpkgs";

    # --- Nix Flake Management ---
    # Update all your flake inputs (dependencies) from anywhere
    nfu = "nix flake update --flake ${flakeDir}";
    # Update inputs, then review the diff and activate
    nup = "nfu && hms";
  };
}
