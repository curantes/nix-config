# Google's Antigravity CLI (agy), set up like Claude Code as far as it can be:
# commands run in its sandbox without prompts, credentials are out of reach,
# and what runs outside the sandbox is a short list. Off by default; hosts opt
# in. The `agy` on PATH is the wrapper from pkgs/agy-guard, which adds what
# settings can't do. Needs an AppArmor profile on Ubuntu (see README).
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
  # Built here rather than taken from the flake overlay, so the module works
  # in flakes that import it without applying the overlay.
  guard = pkgs.callPackage ../pkgs/agy-guard { };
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
      package = guard;

      # Merge declared keys into a writable settings.json, so /model, /config
      # etc. can still save. Declared keys win on switch.
      mutableSettings = true;

      # Not `auto` mode: there a classifier, not the user, lets commands out
      # of the sandbox, and files outside the project are read without asking.
      # The wrapper sets the last two for each session as well.
      settings = {
        agentMode = "accept-edits";
        colorScheme = "Catppuccin Mocha";
        enableTerminalSandbox = true;
        toolPermission = "proceed-in-sandbox";
      };

      # Rules shape the sandbox too: readable and writable paths are mounted,
      # read_url hosts are let through. They need absolute paths. Deny wins.
      permissions = {
        allow =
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
        deny =
          map (path: "read_file(${home}/${lib.removeSuffix "/" path})") (agents.credentials ++ [ ".claude/" ])
          ++ [
            # Writable by default, but programs run what is in there: direnv
            # its dev shells, for one.
            "write_file(${home}/.cache)"
            # For the user to run. agy ignores a hook that crashes, so there
            # is no guard like Claude Code's for these.
            "command(git push)"
            "command(git pull)"
            "command(git fetch)"
          ];
        ask = [ ];
      };

      skills = lib.mkMerge [
        agents.skills
        (lib.mkIf cfg.skills.enable (lib.mapAttrs (_: folder: "${packs}/${folder}") packs.skills))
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
      (pkgs.callPackage ../pkgs/agy-selftest { })
    ]
    # For the security-audit scripts. Low priority, so a home that installs
    # its own Node keeps it.
    ++ lib.optional cfg.skills.enable (lib.lowPrio pkgs.nodejs-slim);
  };
}
