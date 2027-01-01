# What the coding agents share, whichever of them a home has: their global
# instructions and my own skills. Each agent's module puts these where that
# agent reads them, and adds what is specific to it.
{ config, lib, ... }:
{
  options.nix-config = {
    # Turning it off leaves the live settings.json, which then fails closed
    # (see Coding agents in the README).
    claude-code.enable = lib.mkEnableOption "Claude Code's configuration" // {
      default = true;
    };

    agents = {
      instructions = lib.mkOption {
        type = lib.types.lines;
        default = "";
        description = ''
          Global instructions for every enabled agent, as Markdown. Hosts
          append their own conventions with lib.mkAfter.
        '';
      };
      skills = lib.mkOption {
        type = lib.types.attrsOf lib.types.path;
        default = { };
        description = "Skill folders for every enabled agent, by skill name.";
      };
    };
  };

  # Keep it short, it is loaded into every session. Only what holds for every
  # agent: how a sandbox or its permissions work differs, so that goes in the
  # agent's own module.
  config.nix-config.agents.instructions = ''
    # Environment

    - Ubuntu with Nix + home-manager (flake at ${config.programs.nh.homeFlake}).
    - Dotfiles under ~/.config are mostly read-only symlinks into /nix/store:
      change the module that declares them (in that flake, or in the
      nix-config modules it imports) instead of editing them, then ask
      the user to run `! nh home switch` (it fails in the sandbox).
    - Prefer `rg`, `fd` and `ast-grep` for searching.
    - A project's tools come from its flake's dev shell, loaded by
      nix-direnv. If the project needs one that's missing there, add it to
      the dev shell; if the project has no flake, suggest adding one.
      Changes load on the host when the user runs `nix-direnv-reload` and
      restarts you from that shell.
    - A new flake dev shell starts from the template
      `github:curantes/nix-config#project`: `flake.nix` with lint checks,
      and an `.envrc` with only `use flake` (programs.direnv sets the
      cache location and manual reload for every project).
    - Commits you make are unsigned on purpose; don't try to sign them.
    - Before you finish a change, run the project's check from the repo
      root as a standalone command: `git config claude.checkCommand` if
      set, else `just check` if the justfile has that recipe and it takes
      no arguments, else `nix flake check`. Markdown/docs-only changes
      don't need it.
  '';
}
