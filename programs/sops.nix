# Needs the sops-nix module, which flake.nix adds for the hosts using it.
{ config, ... }:
{
  sops = {
    # The default location of your encrypted secrets file
    defaultSopsFile = ../secrets/secrets.yaml;
    defaultSopsFormat = "yaml";

    # Point to the local private key
    age.keyFile = "${config.home.homeDirectory}/.config/sops/age/keys.txt";

    # Dynamic paths for standalone generic Linux (%r expands to $XDG_RUNTIME_DIR)
    defaultSymlinkPath = "%r/secrets";
    defaultSecretsMountPoint = "%r/secrets.d";

    # --- DECLARE YOUR SECRETS HERE ---
    secrets = {
    };
  };
}
