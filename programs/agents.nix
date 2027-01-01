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
      allowedHosts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        description = "Hosts sandboxed commands reach without a prompt.";
      };
      credentials = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        description = ''
          Files no agent may read, relative to the home directory. Folders end
          in a slash.
        '';
      };
      ghReadOnly = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        internal = true;
        description = "gh subcommands that only read.";
      };
    };
  };

  # Read-only sources for code and packages. Each takes writes only with
  # credentials, which the sandbox can't read (and none takes anonymous
  # uploads, unlike paste sites or webhooks), but a token pasted into a prompt
  # would still let a command push to GitHub or publish a package.
  config.nix-config.agents.allowedHosts = [
    # GitHub: clones, archives, raw files and release downloads.
    # api.github.com is left out: gh runs outside the sandbox.
    "github.com"
    "codeload.github.com"
    "raw.githubusercontent.com"
    "objects.githubusercontent.com"
    "release-assets.githubusercontent.com"
    # Nix binary cache, channels and releases.
    "cache.nixos.org"
    "channels.nixos.org"
    "releases.nixos.org"
    # Package registries: npm, PyPI, crates.io.
    "registry.npmjs.org"
    "pypi.org"
    "files.pythonhosted.org"
    "crates.io"
    "index.crates.io"
    "static.crates.io"
  ];

  config.nix-config.agents.credentials = [
    ".ssh/"
    ".gnupg/"
    ".config/sops/"
    # Atuin is enabled on every host; holds its encryption key and history DB.
    ".local/share/atuin/"
    # Cluster, forge and registry credentials. Keep kubeconfigs under
    # ~/.kube: copies elsewhere (e.g. ~/Downloads) aren't covered.
    ".kube/"
    ".rancher/"
    ".terraform.d/"
    ".config/gh/"
    ".netrc"
    ".docker/"
    ".config/containers/auth.json"
  ];

  # Anything not listed (pr merge, run rerun, api, secret set, ...) isn't
  # read-only or can't be told apart. `gh api` is left out on purpose: -X/-f
  # turn it into a write. `gh attestation verify` is left out because `oci://`
  # contacts arbitrary registries with host credentials outside the sandbox.
  config.nix-config.agents.ghReadOnly = [
    "gh status"
    "gh run list"
    "gh run view"
    "gh run watch"
    "gh pr list"
    "gh pr view"
    "gh pr checks"
    "gh pr diff"
    "gh pr status"
    "gh issue list"
    "gh issue view"
    "gh repo view"
    "gh release list"
    "gh release view"
    "gh workflow list"
    "gh workflow view"
    "gh secret list"
    "gh variable list"
    "gh ruleset list"
    "gh ruleset view"
    "gh ruleset check"
    "gh cache list"
    "gh label list"
    "gh search"
  ];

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
