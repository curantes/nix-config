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
      sops-nix,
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

          modules = [
            ./home.nix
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
    };
}
