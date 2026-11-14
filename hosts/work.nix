# Work laptop. No sops: personal secrets stay off the company machine.
_: {
  imports = [
    ../profiles/base.nix
    ../profiles/desktop.nix
    ../profiles/dev.nix
  ];

  # Release this machine was first installed with; don't bump it.
  home.stateVersion = "26.05";

  # TODO: set the work email. Until then git refuses to commit here
  # instead of silently using the personal address.
  # programs.git.settings.user.email = "";
}
