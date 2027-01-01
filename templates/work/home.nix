# What belongs to this machine only. Everything else comes from
# nix-config's homeModules (flake.nix); override its options here.
{ config, lib, ... }:
{
  # Release this machine was first installed with; set it once to the
  # current home-manager release and don't bump it afterwards.
  home.stateVersion = "26.11";

  programs.git = {
    settings.user = {
      name = "Your Name";
      email = "you@example.com";
    };

    # Public key of the SSH key that signs commits and tags (e.g. a FIDO
    # key: `ssh-keygen -t ecdsa-sk`). Remove to commit unsigned.
    signing.key = "${config.home.homeDirectory}/.ssh/id_ecdsa_sk.pub";
  };

  # Remotes of public repos: commits and pushes there go through gitleaks
  # with ~/.config/git/leak-denylist.toml (see nix-config's README).
  programs.leak-guard.guardedRemotes = [
    "git@github.com:curantes/**"
    "https://github.com/curantes/**"
  ];

  # Make every SSH connection use a post-quantum key exchange (github.com
  # always does). Hosts that can't go in ~/.ssh/config.local with their
  # own KexAlgorithms.
  # nix-config.ssh.requirePostQuantum = true;

  # SSH hosts of this machine only.
  # programs.ssh.settings."git.example.com".User = "git";

  # Coding agents: Claude Code's configuration is on by default, Antigravity
  # CLI (agy) is off. Use either or both. agy's sandbox needs an AppArmor
  # profile on Ubuntu, installed once with sudo (see nix-config's README).
  # nix-config.claude-code.enable = false;
  # nix-config.antigravity = {
  #   enable = true;
  #   skills.enable = true;
  # };

  # Instructions for coding agents that only hold on this machine.
  # nix-config.agents.instructions = lib.mkAfter ''
  #   - Say what they should know here.
  # '';

  # Hosts coding agents' sandboxed commands may reach, e.g. an internal
  # package mirror. Lists set here are appended to nix-config's instead
  # of replacing them; the same goes for nix-config.agents.credentials.
  # nix-config.agents.allowedHosts = [
  #   "registry.example.com"
  # ];
}
