{ config, lib, ... }:
let
  flakeDir = config.programs.nh.homeFlake;
in
{
  programs.bash = {
    enable = true;
    historyControl = [ "ignoreboth" ];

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
    # Ctrl-R belongs to Atuin.
    historyWidget.bash.command = "";

    # fzf's own file walker lists what git ignores (build output, caches);
    # fd leaves it out. --follow because dotfiles are links to the store.
    # Ctrl-T finds files and directories, Alt-C goes to a directory.
    defaultCommand = "fd --type f --hidden --follow --exclude .git";
    fileWidget = {
      command = "fd --hidden --follow --exclude .git";
      options = [
        "--preview 'if [ -d {} ]; then eza --all --color=always {}; else bat --color=always --style=numbers --line-range=:200 {}; fi'"
      ];
    };
    changeDirWidget = {
      command = "fd --type d --hidden --follow --exclude .git";
      options = [ "--preview 'eza --all --color=always {}'" ];
    };
  };

  programs.zoxide = {
    enable = true;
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

    # Atuin writes a default config.toml when it runs without one, which
    # would then block the switch.
    forceOverwriteSettings = true;

    # Options documentation: https://docs.atuin.sh/configuration/config/
    settings = {
      # History stays on the machine unless a host opts in (hosts/purple.nix).
      auto_sync = lib.mkDefault false;
      inline_height = 10; # Height of the Atuin UI window
      # The up arrow only goes through this session's commands; Ctrl-R
      # searches everything.
      filter_mode_shell_up_key_binding = "session";
    };
  };

  programs.carapace.enable = true;

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true; # Enables fast, cached nix-shell loads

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

  # Aliases ls, ll (-l), la (-a), lla (-la) and lt (--tree) to eza.
  programs.eza = {
    enable = true;
    icons = "auto";
    git = true;
  };

  home.shellAliases = {
    cat = "bat";
    grep = "grep --color=auto";

    # --- Home Manager Workflow ---
    # hms (switch) is a function, see programs.bash.initExtra.
    hme = "nvim ${flakeDir}"; # Quick open config in Neovim from anywhere

    # --- Nix Maintenance & Cleanup ---
    # Manual run of the weekly nh-clean timer (programs/nh.nix)
    nix-clean = "nh clean user ${lib.escapeShellArgs config.programs.nh.clean.extraArgs}";

    # --- Nix Flake Management ---
    # Update all your flake inputs (dependencies) from anywhere
    nfu = "nix flake update --flake ${flakeDir}";
    # Update inputs, then review the diff and activate
    nup = "nfu && hms";
  };
}
