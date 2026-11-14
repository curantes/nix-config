# Personal laptop.
_: {
  imports = [
    ../profiles/base.nix
    ../profiles/desktop.nix
    ../profiles/dev.nix
    ../programs/sops.nix
  ];

  # Release this machine was first installed with; don't bump it.
  home.stateVersion = "26.05";

  programs.git.settings.user.email = "matthias.eliasson@gmail.com";
}
