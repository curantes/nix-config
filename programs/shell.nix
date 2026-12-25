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

    # zoxide's cd (below) takes flags for keywords: give `cd -P dir` and
    # the like to the builtin. Ordered after zoxide's own init (2000).
    initExtra = lib.mkMerge [
      (lib.mkOrder 2001 ''
        cd() {
          case "''${1-}" in
            -[LPe@]*) builtin cd "$@" ;;
            *) __zoxide_z "$@" ;;
          esac
        }
      '')
      # nh shows the package diff and asks before activating; the flake
      # comes from NH_HOME_FLAKE (programs/nh.nix). host-check then warns
      # about what a switch doesn't cover. Not an alias, so that arguments
      # (`hms --dry`) reach nh.
      ''
        hms() {
          nh home switch --ask "$@" && host-check
        }
      ''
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
    # `cd` jumps to visited directories by keyword when its argument isn't
    # a path; `cdi` picks one interactively. Replaces `z` and `zi`.
    options = [
      "--cmd"
      "cd"
    ];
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

    # Agents can write to a repository, but not to this shell: direnv asks
    # again when .envrc changes, but runs what its cache and flake.nix say
    # without asking. So for every project (tested by checks/direnv.nix):
    # - the cache (dev shell, GC roots, `layout` venvs) lives outside the
    #   repository instead of in .direnv/;
    # - flake changes load only on `nix-direnv-reload`, also the first
    #   time: read the diff, then run it.
    # This file is sourced after nix-direnv's and before the .envrc.
    stdlib = ''
      direnv_layout_dir() {
        local hash
        hash=$(sha256sum <<<"$PWD")
        echo "''${direnv_layout_dir:-''${XDG_CACHE_HOME:-$HOME/.cache}/direnv/layouts/''${PWD##*/}-''${hash:0:16}}"
      }
      nix_direnv_manual_reload
    '';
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
    # hms (switch) is a function, see programs.bash.initExtra.
    hme = "nvim ${flakeDir}"; # Quick open config in Neovim from anywhere
    hml = "home-manager generations"; # List all your active/past generations

    # --- Nix Maintenance & Cleanup ---
    # Manual run of the weekly nh-clean timer (programs/nh.nix)
    nix-clean = "nh clean user ${lib.escapeShellArgs config.programs.nh.clean.extraArgs}";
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
