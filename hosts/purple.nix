# Personal laptop.
_: {
  imports = [
    ../profiles/base.nix
    ../profiles/desktop.nix
    ../profiles/dev.nix
    ../programs/sops.nix
  ];

  programs.git.settings.user.email = "matthias.eliasson@gmail.com";
}
