{
  description = "Home Manager Configuration for Ubuntu 26.04";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    catppuccin = {
      url = "github:catppuccin/nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      home-manager,
      ...
    }@inputs:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };

      mkHome =
        { username, host }:
        home-manager.lib.homeManagerConfiguration {
          inherit pkgs;

          # Pass flake inputs down to all imported modules
          extraSpecialArgs = { inherit inputs; };

          # The host file picks its profiles/ and extra programs/.
          modules = [
            ./hosts/${host}.nix
            {
              home.username = username;
              home.homeDirectory = "/home/${username}";
            }
          ];
        };
    in
    rec {
      formatter.${system} = pkgs.nixfmt-tree;

      # `home-manager switch` picks "$USER@$(hostname)", then "$USER".
      homeConfigurations = {
        "curantes@purple" = mkHome {
          username = "curantes";
          host = "purple";
        };
        "matthias.eliasson@work" = mkHome {
          username = "matthias.eliasson";
          host = "work";
        };
        curantes = homeConfigurations."curantes@purple";
        "matthias.eliasson" = homeConfigurations."matthias.eliasson@work";
      };

      # `nix flake check` builds every host, so a change made on one
      # machine can't silently break the other. Only user@host entries:
      # the bare-username aliases are the same derivations.
      checks.${system} = nixpkgs.lib.mapAttrs' (
        name: cfg: nixpkgs.lib.nameValuePair "home-${name}" cfg.activationPackage
      ) (nixpkgs.lib.filterAttrs (name: _: nixpkgs.lib.hasInfix "@" name) homeConfigurations);
    };
}
