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
      self,
      nixpkgs,
      home-manager,
      ...
    }@inputs:
    let
      inherit (nixpkgs) lib;

      # Every system a host may use; add one here before using it in mkHome.
      forAllSystems = lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
      ];

      pkgsFor = forAllSystems (
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfree = true;
          overlays = [ self.overlays.default ];
        }
      );

      # username: login name on the machine
      # host:     hosts/<host>.nix, picks profiles and machine settings
      # user:     users/<user>.nix, the person behind the login
      mkHome =
        {
          username,
          host,
          user,
          system,
        }:
        let
          homeDirectory = "/home/${username}";
        in
        home-manager.lib.homeManagerConfiguration {
          pkgs = pkgsFor.${system};

          # Extra arguments for all imported modules: the flake inputs and
          # the path of this repo's checkout on the machine.
          extraSpecialArgs = {
            inherit inputs;
            flakeDir = "${homeDirectory}/.config/home-manager";
          };

          modules = [
            ./hosts/${host}.nix
            ./users/${user}.nix
            {
              home.username = username;
              home.homeDirectory = homeDirectory;
            }
          ];
        };

      # One entry per machine, keyed "<username>@<hostname>".
      homes = {
        "curantes@purple" = {
          username = "curantes";
          host = "purple";
          user = "matthias";
          system = "x86_64-linux";
        };
        "matthias.eliasson@work" = {
          username = "matthias.eliasson";
          host = "work";
          user = "matthias";
          system = "x86_64-linux";
        };
      };
    in
    {
      formatter = forAllSystems (system: pkgsFor.${system}.nixfmt-tree);

      # Local packages not in nixpkgs, available to modules as pkgs.<name>.
      overlays.default = final: _prev: {
        cship = final.callPackage ./pkgs/cship.nix { };
      };

      # `nix build .#cship` tests a version bump without a full switch.
      packages = forAllSystems (system: {
        inherit (pkgsFor.${system}) cship;
      });

      # `home-manager switch` picks "$USER@$(hostname)", then "$USER".
      homeConfigurations = lib.mapAttrs (_: mkHome) homes // {
        curantes = self.homeConfigurations."curantes@purple";
        "matthias.eliasson" = self.homeConfigurations."matthias.eliasson@work";
      };

      # `nix flake check` builds every host, so a change made on one
      # machine can't silently break the other.
      checks = forAllSystems (
        system:
        lib.mapAttrs' (
          name: _: lib.nameValuePair "home-${name}" self.homeConfigurations.${name}.activationPackage
        ) (lib.filterAttrs (_: home: home.system == system) homes)
      );
    };
}
