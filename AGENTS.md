Instructions for coding agents, read by both Claude Code and Antigravity CLI.
Don't add a `CLAUDE.md`: Claude Code would read that instead of this file.

# Commands

- Full check: `nix flake check`, as a standalone command. It builds every
  configuration, validates the Claude Code settings and runs the tests.
- One package's tests: `nix build .#claude-git-guard.tests.bats` (same for
  `agy-selftest`, `claude-check-gate`, `claude-selftest`,
  `host-check`, `sbx-nightly`); for the skill
  packs `nix build .#claude-skills.tests.validate`.
- What a switch would change: the `verify` skill. Use it before handing over
  `! nh home switch`.
- Format: `nixfmt FILE`. A hook does this after Edit and Write, not after
  changes made with Bash.
- `git add` new files before building: flakes only see tracked files.
- `nix fmt`, `nix eval` and `nh home switch` fail in Claude Code's
  sandbox. The user runs the switch with `!`.

# Conventions

- This repository is public. Nothing about an employer goes in, and no
  names of private repositories, commit messages and PR texts included.
- `profiles/` and `programs/` are also imported by a work machine's own
  flake. Anything personal goes in `hosts/purple.nix`, as an opt-in.
- Set a home-manager option only when it changes behaviour the user wants.
  Don't restate defaults.
- Read `docs/SECURITY.md` before changing hooks, permissions, the sandbox or
  plugins: it has the threat model and what was already decided against.
- Hooks run outside the sandbox: they must never run code from the
  repository Claude works in. A change to one needs a bats test.

# Gotchas

- Claude Code settings are merged into a writable
  `~/.claude/settings.json`. A declared list replaces the live one, but a
  key dropped here stays set there: to turn a setting off, set it to its
  off value.
- `claude-check-gate` and `claude-skills` are also installed by the
  claude-nix kit in curantes/sbx-config, so a change to their interface
  can break it.
- This repository's skills are in `.agents/skills`; `.claude/skills` links to
  each. Claude Code's sandbox can't write either: edit those files with Edit or
  Write, and let the user run git commands that would change them (switching
  to a branch where they differ, say).
- `catppuccin.autoEnable` looks redundant, but upstream warns without it.
