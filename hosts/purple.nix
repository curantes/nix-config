# Personal desktop: the shared modules (flake.nix) plus what is personal.
{
  config,
  lib,
  ...
}:
{
  imports = [ ../programs/sops.nix ];

  # Release this machine was first installed with; don't bump it.
  home.stateVersion = "26.05";

  # This machine has the writable checkout of nix-config.
  nix-config.checkout = "${config.xdg.configHome}/home-manager";

  # Every SSH connection must use a post-quantum key exchange.
  nix-config.ssh.requirePostQuantum = true;

  # The only key offered to github.com, whatever else the agent holds. ssh
  # doesn't look for this file name by itself.
  programs.ssh.settings."github.com" = {
    IdentityFile = "${config.home.homeDirectory}/.ssh/id_ecdsa_p384";
    IdentitiesOnly = true;
  };

  programs.git = {
    settings = {
      user.email = "matthias.eliasson@gmail.com";
      # github.com's HTTPS is classical TLS only (X25519, probed
      # 2026-12-13), its SSH uses ML-KEM: fetch and push my repos, private
      # ones included, over SSH even when given an HTTPS URL.
      url."git@github.com:curantes/".insteadOf = "https://github.com/curantes/";
    };
    signing = {
      key = "${config.home.homeDirectory}/.ssh/id_ecdsa_p384.pub";
      # Keys git trusts when verifying signatures (%G?, log
      # --show-signature): the signing keys registered on GitHub. The
      # Ed25519 key is retired: valid-before limits it to older commits.
      allowedSigners = ''
        matthias.eliasson@gmail.com namespaces="git",valid-before="20270108" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIM72v48pAXOdirFM3z5CLrSQF4otzF1UU0uVbLjFABl purple
        matthias.eliasson@gmail.com namespaces="git" ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBPFEYBmhgnfXmWi8FswcehPKDHkKnOXH34OOluW6zwt1Rmt8ugUhTFpaiGFrH7T27s0rZM27JVgJxGmKswCf9dT52ZzVKPluPO01TGJ4SopHNw0x/PPKpj+PkkRukFMdUw== purple
      '';
    };
  };

  # My public repos: commits and pushes there go through gitleaks, and
  # every pushed commit must carry a signature from allowedSigners above.
  programs.leak-guard = {
    guardedRemotes = [
      "git@github.com:curantes/**"
      "https://github.com/curantes/**"
    ];
    requireSignedPush = true;
  };

  # Sync shell history; the encryption key comes from sops, linked where
  # Atuin looks for it by default.
  programs.atuin.settings.auto_sync = true;
  sops.secrets.atuin_key.path = "${config.xdg.dataHome}/atuin/key";

  # Skill packs (selected mattpocock-skills, Cloudflare's security-audit),
  # built from pinned flake inputs as skills-only plugins.
  nix-config.claude-code.skills.enable = true;

  # Antigravity CLI (`agy`) next to Claude Code, with the same skills.
  nix-config.antigravity = {
    enable = true;
    skills.enable = true;
  };

  # Try this repository's next flake.lock update every night, in sbx.
  nix-config.sbx-nightly = {
    enable = true;
    repository = "https://github.com/curantes/nix-config";
  };

  # For every agent and every project.
  nix-config.agents = {
    # My own skills. Skills for this repository only are in .claude/skills.
    skills.pr-handoff = ../skills/pr-handoff;

    instructions = lib.mkAfter ''
      - Secrets are managed with sops-nix; never print or decrypt them.

      # Git

      - Once the project's check has passed and any review findings are fixed,
        commit without asking: your own changes only, staged by name, on a
        branch off main (create one if needed), never on main itself.
      - Then write the PR body to a file in the scratchpad and give the user
        the `!` commands to paste, in order: `git resign origin/main`,
        `git push -u origin BRANCH`, `gh pr create` with `--title` and
        `--body-file`. Merging is the user's step.
      - Commit messages follow Conventional Commits 1.0.0 and https://cbea.ms/git-commit/:
        `type(scope)!: imperative summary` (lowercase, no period, ~50 chars, max 72),
        blank line, body wrapped at 72 explaining what and why, then trailers.
      - PR descriptions use the `mattpocock-skills:pr` template with a `## Why`
        section added at the top: one to three sentences on the problem and why
        this approach, plus the issue link if there is one. Small PRs such as
        lock file bumps need only Summary and Evidence.

      # Dependencies

      - Renovate owns dependency PRs, including `[SECURITY]` PRs via
        `vulnerabilityAlerts`. In Renovate-managed repos keep Dependabot
        alerts on (Renovate reads them) and Dependabot security/version
        updates off; never add a `.github/dependabot.yml`.
    '';
  };

  programs.claude-code = {
    settings = {
      # Auto mode classifier context. It names personal repositories.
      # "$defaults" in environment also trusts the repository a session
      # starts in, listed or not: run outsiders' code in sbx instead.
      # Switching replaces the live lists with this file; after Claude Code
      # changes them, re-export:
      #   jq .autoMode ~/.claude/settings.json > hosts/purple-auto-mode.json
      autoMode = lib.importJSON ./purple-auto-mode.json;

      # No Gmail, Calendar or Drive in Claude Code: unused here, and mail or
      # documents others wrote could carry instructions into a session that
      # can send mail. They stay available in the Claude apps.
      disableClaudeAiConnectors = true;

      # Replaced by the Nix-built pack below. Settings are merged into the
      # live settings.json, so dropping the key wouldn't disable it.
      enabledPlugins."mattpocock-skills@mattpocock" = false;
    };
  };
}
