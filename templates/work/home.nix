# What belongs to this machine only. Everything else comes from
# nix-config's homeModules (flake.nix); override its options here.
{ config, ... }:
{
  # Release this machine was first installed with; don't bump it.
  home.stateVersion = "26.05";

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
}
