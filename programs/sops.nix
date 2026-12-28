# Needs the sops-nix module, which flake.nix adds for the hosts using it.
{ config, ... }:
{
  sops = {
    # Hosts declare the secrets they use (hosts/purple.nix).
    defaultSopsFile = ../secrets/secrets.yaml;

    age.keyFile = "${config.home.homeDirectory}/.config/sops/age/keys.txt";

    # Next to the decrypted files (%r/secrets.d) instead of in ~/.config;
    # %r is $XDG_RUNTIME_DIR.
    defaultSymlinkPath = "%r/secrets";
  };
}
