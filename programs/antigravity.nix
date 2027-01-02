# Google's Antigravity CLI (agy), set up like Claude Code as far as it can be:
# commands run in its sandbox without prompts, credentials are out of reach,
# and what runs outside the sandbox is a short list. Off by default; hosts opt
# in. The `agy` on PATH is wrapped with makeWrapper to set environment
# variables only. Needs an AppArmor profile on Ubuntu (see README).
{
  config,
  lib,
  pkgs,
  claude-skill-sources,
  ...
}:
let
  cfg = config.nix-config.antigravity;
  mocha = import ./mocha.nix;
  inherit (config.nix-config) agents;
  home = config.home.homeDirectory;
  # Baseline allow and deny rules, written to settings.json and passed to
  # agy-selftest so it can detect drift from live /permissions or "Always
  # Allow" edits.
  allowRules =
    # Outside the sandbox without a prompt, like Claude Code's
    # excludedCommands. Rules match the start of a command, so `gh auth
    # status` is left out: --show-token could follow it. Output sent to a
    # file elsewhere, or a second command, asks. nix asks too: a flake
    # can copy any file the user can read into the store.
    map (command: "command(${command})") agents.ghReadOnly
    # Subdomains are included, so github.com lets api.github.com in:
    # without the gh login, which the sandbox can't read.
    ++ map (host: "read_url(${host})") agents.allowedHosts
    # Not all of /nix: the daemon's socket is in there.
    ++ map (path: "read_file(${path})") [
      "/nix/store"
      "/nix/var/nix/profiles"
      "${home}/.nix-profile"
      "${home}/.local/state/nix/profiles"
    ];
  denyRules =
    map (path: "read_file(${home}/${lib.removeSuffix "/" path})") (
      agents.credentials
      ++ [
        ".claude/"
        # Private leak-guard denylist; git commit runs outside agy's sandbox.
        ".config/git/leak-denylist.toml"
      ]
    )
    ++ [
      # Decrypted sops-nix runtime secrets under /run/user/<uid>/secrets*.
      "read_file(/run/user)"
      # Writable by default, but programs run what is in there: direnv
      # its dev shells, for one.
      "write_file(${home}/.cache)"
      # Workspace-relative protections for agent config, git metadata and
      # .env files. Repositories should have the folders agents
      # read (see README).
      "write_file(.git)"
      "write_file(.agents)"
      "write_file(.agent)"
      "write_file(_agents)"
      "write_file(_agent)"
      "write_file(.gemini)"
      "write_file(.claude)"
      "read_file(.env)"
      # File rules have no globs, so the common names.
      "read_file(.env.local)"
      "read_file(.env.development)"
      "read_file(.env.production)"
      "read_file(.env.test)"
      # For the user to run. agy ignores a hook that crashes, so there
      # is no guard like Claude Code's for these.
      "command(git push)"
      "command(git pull)"
      "command(git fetch)"
    ];
  # Mirror how home-manager merges `permissions` and `settings.permissions` via
  # `lib.recursiveUpdate` (so `permissions.*` appends across modules, while
  # `settings.permissions.*` overrides the list).
  agyCfg = config.programs.antigravity-cli;
  mergedPermissions = lib.recursiveUpdate (lib.optionalAttrs (agyCfg.permissions != null) (
    lib.filterAttrs (_: value: value != null) agyCfg.permissions
  )) (agyCfg.settings.permissions or { });
  # Thin Nix wrapper for environment variables only: execs directly into
  # nixpkgs' binary so programs/antigravity.apparmor still matches it.
  agyWrapped = pkgs.symlinkJoin {
    name = "antigravity-cli-wrapped-${lib.getVersion pkgs.antigravity-cli}";
    paths = [ pkgs.antigravity-cli ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      if [[ -L $out/bin ]]; then
        target=$(readlink "$out/bin")
        rm "$out/bin"
        mkdir -p "$out/bin"
        ln -s "$target"/* "$out/bin/"
      fi
      rm "$out/bin/agy"
      makeWrapper ${lib.getExe pkgs.antigravity-cli} "$out/bin/agy" \
        --set AGY_CLI_DISABLE_AUTO_UPDATE true \
        --set NODE_USE_ENV_PROXY 1 \
        --set GIT_CONFIG_COUNT 2 \
        --set GIT_CONFIG_KEY_0 commit.gpgSign \
        --set GIT_CONFIG_VALUE_0 false \
        --set GIT_CONFIG_KEY_1 tag.gpgSign \
        --set GIT_CONFIG_VALUE_1 false
    '';
    meta.mainProgram = "agy";
  };
  packs = pkgs.callPackage ../pkgs/claude-skills { sources = claude-skill-sources; };
in
{
  options.nix-config.antigravity = {
    enable = lib.mkEnableOption "Antigravity CLI (agy) and its configuration";
    skills.enable = lib.mkEnableOption "the skills from pkgs/claude-skills in Antigravity CLI";
  };

  config = lib.mkIf cfg.enable {
    programs.antigravity-cli = {
      enable = true;
      package = agyWrapped;

      # Merge declared keys into a writable settings.json, so /model, /config
      # etc. can still save (agy replaces symlinks on write). Declared keys
      # win on switch.
      mutableSettings = true;

      # Not `auto` mode: there a classifier, not the user, lets commands out
      # of the sandbox, and files outside the project are read without asking.
      settings = {
        agentMode = "accept-edits";
        agentViewOnStart = false;
        colorScheme = "Catppuccin Mocha";
        enableTerminalSandbox = true;
        toolPermission = "proceed-in-sandbox";
      };

      # Rules shape the sandbox too: readable and writable paths are mounted,
      # read_url hosts are let through. Deny wins.
      permissions = {
        allow = allowRules;
        deny = denyRules;
        ask = [ ];
      };

      # agy ships /grill-me built-in (using its own ask_question UI), which
      # shadows mattpocock's grill-me shim and duplicates grilling. Keep both
      # in pkgs/claude-skills for Claude Code, skip them here.
      skills = lib.mkMerge [
        agents.skills
        (lib.mkIf cfg.skills.enable (
          lib.mapAttrs (_: folder: "${packs}/${folder}") (
            builtins.removeAttrs packs.skills [
              "grill-me"
              "grilling"
            ]
          )
        ))
      ];

      # ~/.gemini/AGENTS.md: what every agent is told (programs/agents.nix),
      # then what only holds for agy.
      context.AGENTS = lib.mkMerge [
        (lib.mkBefore agents.instructions)
        ''
          # Antigravity CLI

          - Commands run in a sandbox without a prompt. Ask to run one outside it
            only when it can't work inside; the user has to approve each.
          - Read-only `gh` commands (`gh run list/view`, `gh pr view/checks`,
            ...) run outside the sandbox without a prompt, as standalone commands
            (no pipes, `;`, `&&` or `cd`).
          - `nix` needs a daemon the sandbox hides, so run it outside, the
            project's check `nix flake check` included.
          - A missing tool is no blocker: run `nix build --no-link
            --print-out-paths nixpkgs#<tool>`, then the binary from the printed
            store path.
          - `git add` and `git commit` need to run outside the sandbox, since `.git`
            is read-only in it. `git push`, `pull` and `fetch` are denied: give
            them to the user as `!` commands.
          - `.agents`, `.gemini` and `.claude` folders are read-only for you.
          - Skills have no prefix here: `mattpocock-skills:pr` is `pr`.
        ''
      ];
    };

    # Selected by name in the settings above, or with /theme.
    home.file.".gemini/antigravity-cli/themes/catppuccin-mocha.json".text = builtins.toJSON {
      name = "Catppuccin Mocha";
      base = "dark";
      colors = with mocha; {
        bg = base;
        fg = text;
        accent = mauve;
        border = overlay0;
        userFg = blue;
        agentFg = green;
        addFg = green;
        removeFg = red;
        lineNumFg = overlay1;
        toolFg = peach;
        taskFg = lavender;
        errorFg = red;
        warningFg = yellow;
        linkFg = sapphire;
        mutedFg = subtext0;
        dimFg = overlay1;
      };
      code = with mocha; {
        keyword = mauve;
        string = green;
        comment = overlay2;
        number = peach;
        type = yellow;
        func = blue;
        atom = peach;
        variable = text;
        builtin = red;
        operator = sky;
        meta = peach;
        property = lavender;
        tag = blue;
      };
    };

    home.packages = [
      # Checks the live setup, sandbox included; run it after an update.
      (pkgs.callPackage ../pkgs/agy-selftest {
        baselineAllow = mergedPermissions.allow or [ ];
        baselineDeny = mergedPermissions.deny or [ ];
      })
    ]
    # For the security-audit scripts. Low priority, so a home that installs
    # its own Node keeps it.
    ++ lib.optional cfg.skills.enable (lib.lowPrio pkgs.nodejs-slim);
  };
}
