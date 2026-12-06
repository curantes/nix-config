{ lib, pkgs, ... }:
let
  # From the flake overlay (pkgs/cship.nix).
  inherit (pkgs) cship;

  # PostToolUse hook: format .nix files Claude edits. On a parse error, exit 2
  # feeds nixfmt's message back to Claude so it fixes the syntax.
  formatNix = pkgs.writeShellApplication {
    name = "claude-format-nix";
    runtimeInputs = [
      pkgs.jq
      pkgs.nixfmt
    ];
    text = ''
      file=$(jq -r '.tool_input.file_path // empty')
      [[ $file == *.nix && -f $file ]] || exit 0
      if ! out=$(nixfmt "$file" 2>&1); then
        echo "$out" >&2
        exit 2
      fi
    '';
  };

  # Read-only gh subcommands. They run outside the sandbox so gh can read its
  # token, and are auto-allowed. Anything not listed (pr merge, run rerun,
  # api, secret set, ...) stays sandboxed, where ~/.config/gh is unreadable,
  # so it fails instead of acting. `gh api` is left out on purpose: -X/-f
  # turn it into a write. `gh auth status` is exact-match so --show-token
  # can't ride along.
  ghReadOnly = [
    "gh auth status"
    "gh status"
    "gh status *"
    "gh run list *"
    "gh run view *"
    "gh run watch *"
    "gh pr list *"
    "gh pr view *"
    "gh pr checks *"
    "gh pr diff *"
    "gh pr status *"
    "gh issue list *"
    "gh issue view *"
    "gh repo view *"
    "gh release list *"
    "gh release view *"
    "gh workflow list *"
    "gh workflow view *"
    "gh attestation verify *"
    "gh secret list *"
    "gh variable list *"
    "gh ruleset list *"
    "gh ruleset view *"
    "gh ruleset check *"
    "gh cache list *"
    "gh label list *"
    "gh search *"
  ];

  # Catppuccin Mocha (https://catppuccin.com/palette)
  mocha = {
    rosewater = "#f5e0dc";
    flamingo = "#f2cdcd";
    pink = "#f5c2e7";
    mauve = "#cba6f7";
    red = "#f38ba8";
    maroon = "#eba0ac";
    peach = "#fab387";
    yellow = "#f9e2af";
    green = "#a6e3a1";
    teal = "#94e2d5";
    sky = "#89dceb";
    sapphire = "#74c7ec";
    blue = "#89b4fa";
    lavender = "#b4befe";
    text = "#cdd6f4";
    subtext1 = "#bac2de";
    subtext0 = "#a6adc8";
    overlay2 = "#9399b2";
    overlay1 = "#7f849c";
    overlay0 = "#6c7086";
    surface2 = "#585b70";
    surface1 = "#45475a";
    surface0 = "#313244";
    base = "#1e1e2e";
    mantle = "#181825";
    crust = "#11111b";
  };
in
{
  programs.claude-code = {
    enable = true;

    # Keep the native installer (~/.local/bin/claude): it auto-updates,
    # while the nixpkgs build lags behind upstream releases.
    package = null;

    # Merge declared keys into a writable settings.json instead of a read-only
    # symlink, so /model, /config etc. can still save. Declared keys win on switch.
    mutableSettings = true;

    settings = {
      "$schema" = "https://json.schemastore.org/claude-code-settings.json";
      theme = "custom:catppuccin-mocha";

      statusLine = {
        type = "command";
        command = "${cship}/bin/cship";
        padding = 0;
      };

      permissions = {
        deny = [
          "Read(**/.env)"
          "Read(**/.env.*)"
          "Read(~/.ssh/**)"
          "Read(~/.gnupg/**)"
          "Read(~/.config/sops/**)"
          # Cluster, forge and registry credentials. Read rules also apply to
          # sandboxed Bash commands. Keep kubeconfigs under ~/.kube: copies
          # elsewhere (e.g. ~/Downloads) aren't covered.
          "Read(~/.kube/**)"
          "Read(~/.rancher/**)"
          "Read(~/.terraform.d/**)"
          "Read(~/.config/gh/**)"
          "Read(~/.netrc)"
          "Read(~/.docker/**)"
          "Read(~/.config/containers/auth.json)"
        ];
        # Read-only gh runs unsandboxed (see excludedCommands), so allow it
        # without a prompt. Everything else, `gh api` included, still asks.
        allow = map (c: "Bash(${c})") ghReadOnly;
      };

      # Bash runs in bubblewrap (filesystem limited to the project, network via
      # an allowlisting proxy); sandboxed commands run without permission prompts.
      # Ubuntu's bundled AppArmor profile already lets /usr/bin/bwrap create
      # user namespaces.
      sandbox = {
        enabled = true;
        # Refuse to start when bwrap or socat is missing, instead of running
        # commands unsandboxed.
        failIfUnavailable = true;
        # No dangerouslyDisableSandbox retries: a command the sandbox blocks
        # fails and is reported, instead of silently rerunning outside it
        # (in auto mode the classifier, not the user, approves that retry).
        allowUnsandboxedCommands = false;
        # Excluded commands always run outside the sandbox, where the deny
        # rules above don't apply, so keep them narrow. These need the
        # nix-daemon Unix socket, which the sandbox blocks. Left out, to run
        # by hand with `!`: nix run/shell/develop and home-manager (execute
        # arbitrary code) and nix eval (--impure reads any file). The
        # remaining nix commands still accept --impure, so review them when
        # prompted. Local git works sandboxed; only remote ops need network
        # and the credential helper.
        excludedCommands = [
          "nix build *"
          "nix flake check *"
          "nix flake update *"
          "nix flake metadata *"
          "git push *"
          "git pull *"
          "git fetch *"
        ]
        ++ ghReadOnly;
      };

      # Plugins, fetched and updated by Claude Code from the marketplace repo.
      # Their hooks and MCP servers run outside the sandbox.
      extraKnownMarketplaces.mattpocock.source = {
        source = "github";
        repo = "mattpocock/skills";
      };
      enabledPlugins."mattpocock-skills@mattpocock" = true;

      hooks.PostToolUse = [
        {
          matcher = "Edit|Write";
          hooks = [
            {
              type = "command";
              command = lib.getExe formatNix;
            }
          ];
        }
      ];
    };

    # Code intelligence: Claude sees diagnostics after edits and can navigate
    # by symbol. Same server as neovim.nix.
    lspServers.nix = {
      command = lib.getExe pkgs.nil;
      extensionToLanguage.".nix" = "nix";
    };

    # Global ~/.claude/CLAUDE.md: keep it short, it is loaded into every session.
    context = ''
      # Environment

      - Ubuntu with Nix + home-manager (flake at ~/.config/home-manager).
      - Dotfiles under ~/.config are mostly read-only symlinks into /nix/store:
        change the matching module in ~/.config/home-manager/programs/ and run
        `home-manager switch --flake ~/.config/home-manager` instead of editing them.
      - Secrets are managed with sops-nix; never print or decrypt them.
      - Prefer `rg`, `fd` and `ast-grep` for searching.

      # Git

      - Commit messages follow Conventional Commits 1.0.0 and https://cbea.ms/git-commit/:
        `type(scope)!: imperative summary` (lowercase, no period, ~50 chars, max 72),
        blank line, body wrapped at 72 explaining what and why, then trailers.

      # Dependencies

      - Renovate owns dependency PRs, including `[SECURITY]` PRs via
        `vulnerabilityAlerts`. In Renovate-managed repos keep Dependabot
        alerts on (Renovate reads them) and Dependabot security/version
        updates off; never add a `.github/dependabot.yml`.
    '';
  };

  # Network relay for the sandbox proxy (bubblewrap comes from Ubuntu).
  home.packages = [ pkgs.socat ];

  # Custom Claude Code theme; select or switch with /theme.
  home.file.".claude/themes/catppuccin-mocha.json".text = builtins.toJSON {
    name = "Catppuccin Mocha";
    base = "dark";
    overrides = with mocha; {
      claude = mauve;
      claudeShimmer = lavender;
      inherit text;
      inverseText = crust;
      inactive = overlay1;
      inactiveShimmer = overlay2;
      subtle = surface2;
      suggestion = lavender;
      permission = blue;
      permissionShimmer = lavender;
      remember = pink;
      success = green;
      error = red;
      warning = yellow;
      warningShimmer = rosewater;
      merged = mauve;
      promptBorder = overlay0;
      promptBorderShimmer = overlay2;
      planMode = teal;
      autoAccept = peach;
      bashBorder = pink;
      ide = sapphire;
      fastMode = yellow;
      fastModeShimmer = rosewater;
      effortUltra = pink;

      # Diff colors blended over base (green/red at 10/20/40%), like Catppuccin editor ports.
      diffAdded = "#394545";
      diffRemoved = "#493446";
      diffAddedDimmed = "#2c323a";
      diffRemovedDimmed = "#33293a";
      diffAddedWord = "#546d5c";
      diffRemovedWord = "#734a5f";

      userMessageBackground = surface0;
      userMessageBackgroundHover = surface1;
      bashMessageBackgroundColor = "#383244"; # pink 12% over base
      memoryBackgroundColor = "#332e46"; # mauve 12% over base
      selectionBg = surface2;
      composerSidebarBackground = mantle;
      rate_limit_fill = blue;
      rate_limit_empty = surface1;
      briefLabelYou = blue;
      briefLabelClaude = mauve;

      red_FOR_SUBAGENTS_ONLY = red;
      blue_FOR_SUBAGENTS_ONLY = blue;
      green_FOR_SUBAGENTS_ONLY = green;
      yellow_FOR_SUBAGENTS_ONLY = yellow;
      purple_FOR_SUBAGENTS_ONLY = mauve;
      orange_FOR_SUBAGENTS_ONLY = peach;
      pink_FOR_SUBAGENTS_ONLY = pink;
      cyan_FOR_SUBAGENTS_ONLY = sky;

      rainbow_red = red;
      rainbow_orange = peach;
      rainbow_yellow = yellow;
      rainbow_green = green;
      rainbow_blue = sapphire;
      rainbow_indigo = lavender;
      rainbow_violet = mauve;
    };
  };

  # cship statusline. Tokens without the `cship.` prefix are passed through to
  # Starship, so they pick up the Catppuccin palette from starship.nix.
  xdg.configFile."cship.toml".source = (pkgs.formats.toml { }).generate "cship.toml" (
    with mocha;
    {
      "$schema" = "https://cship.dev/config-schema.json";
      cship = {
        lines = [
          "$directory$git_branch$git_status"
          "$cship.model $cship.effort $cship.context_bar $cship.cost $cship.usage_limits"
        ];

        model = {
          symbol = " ";
          style = "bold fg:${mauve}";
        };

        effort = {
          symbol = "⚡ ";
          style = "fg:${sapphire}";
          high_style = "fg:${peach}";
          xhigh_style = "bold fg:${peach}";
          max_style = "bold fg:${red}";
        };

        context_bar = {
          symbol = " ";
          filled_char = "●";
          empty_char = "○";
          width = 10;
          style = "fg:${teal}";
          warn_threshold = 50.0;
          warn_style = "fg:${yellow}";
          critical_threshold = 75.0;
          critical_style = "bold fg:${red}";
        };

        cost = {
          symbol = " ";
          style = "fg:${subtext0}";
          warn_threshold = 10;
          warn_style = "fg:${yellow}";
          critical_threshold = 50;
          critical_style = "bold fg:${red}";
        };

        usage_limits = {
          five_hour_format = "󰔟 5h {pct}% ({reset})";
          seven_day_format = "󰃭 7d {pct}% ({reset})";
          separator = " ";
          style = "fg:${subtext1}";
          warn_threshold = 60.0;
          warn_style = "fg:${yellow}";
          critical_threshold = 80.0;
          critical_style = "bold fg:${red}";
        };
      };
    }
  );
}
