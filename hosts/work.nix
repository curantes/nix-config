# Work laptop. No sops: personal secrets stay off the company machine.
_: {
  imports = [
    ../profiles/base.nix
    ../profiles/desktop.nix
    ../profiles/dev.nix
  ];

  # TODO: set the work email. Until then git refuses to commit here
  # instead of silently using the personal address.
  # programs.git.settings.user.email = "";
}
