{
  description = "Home Manager configuration for a work machine";

  # Shared modules and pinned nixpkgs/home-manager come from nix-config;
  # this flake only holds what belongs to this machine. Update both with
  # `nix flake update` (alias: nfu).
  inputs.nix-config.url = "github:curantes/nix-config";

  outputs =
    { nix-config, ... }:
    let
      # Login name on this machine: `home-manager switch` picks the
      # configuration named after it.
      username = "your-login";
    in
    {
      homeConfigurations.${username} = nix-config.lib.mkHome {
        inherit username;
        system = "x86_64-linux";
        modules = with nix-config.homeModules; [
          base
          desktop
          dev
          ./home.nix
        ];
      };
    };
}
