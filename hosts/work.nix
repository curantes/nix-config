# Work laptop. No sops: personal secrets stay off the company machine.
_: {
  imports = [
    ../profiles/base.nix
    ../profiles/desktop.nix
    ../profiles/dev.nix
  ];

  # Release this machine was first installed with; don't bump it.
  home.stateVersion = "26.05";

  # The work email and other employer-specific values are not kept in
  # this repo. Set the email by hand in ~/.config/git/config.local (see
  # README); until then git refuses to commit here instead of silently
  # using the personal address.
}
