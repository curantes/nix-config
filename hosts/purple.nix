# Personal laptop.
{ ... }:
{
  imports = [ ../programs/sops.nix ];

  programs.git.settings.user.email = "matthias.eliasson@gmail.com";
}
