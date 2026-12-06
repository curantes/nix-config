{
  description = "Home Manager modules and configuration for Ubuntu 26.04";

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
    # Docker Sandboxes baseline and templates; only bin/sbx-claude is used.
    sbx-config = {
      url = "github:curantes/sbx-config";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      catppuccin,
      sops-nix,
      sbx-config,
      ...
    }:
    let
      inherit (nixpkgs) lib;

      # Every system a configuration here may use.
      forAllSystems = lib.genAttrs [ "x86_64-linux" ];

      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfree = true;
          overlays = [ self.overlays.default ];
        };

      # Machines configured in this repo, keyed "<username>@<hostname>".
      # Work machines live in their own flake (templates/work).
      homes = {
        "curantes@purple" = {
          username = "curantes";
          system = "x86_64-linux";
          modules = with self.homeModules; [
            base
            desktop
            dev
            sops-nix.homeManagerModules.sops
            ./hosts/purple.nix
            ./users/matthias.nix
          ];
        };
      };

      # What `nix flake init -t .#work` starts from, with placeholders.
      # Checked here so a change to the modules can't break that flake.
      generic = self.lib.mkHome {
        username = "user";
        system = "x86_64-linux";
        modules = with self.homeModules; [
          base
          desktop
          dev
          ./templates/work/home.nix
        ];
      };
    in
    {
      # Building blocks for other flakes (see templates/work). base is
      # needed by the others.
      homeModules = {
        base = {
          imports = [
            catppuccin.homeModules.catppuccin
            ./profiles/base.nix
          ];
        };
        desktop = ./profiles/desktop.nix;
        dev = {
          imports = [ ./profiles/dev.nix ];
          # Passed as a module argument, so flakes that import dev don't
          # need sbx-config as an input of their own.
          _module.args.sbx-config = sbx-config;
        };
      };

      # A home-manager configuration with this flake's nixpkgs (unfree
      # allowed, overlay applied) and home-manager.
      #   username: login name on the machine
      #   modules:  homeModules to use, plus the machine's own settings
      lib.mkHome =
        {
          username,
          system,
          modules,
          homeDirectory ? "/home/${username}",
        }:
        home-manager.lib.homeManagerConfiguration {
          pkgs = pkgsFor system;
          modules = modules ++ [
            {
              home = { inherit username homeDirectory; };
            }
          ];
        };

      templates.work = {
        path = ./templates/work;
        description = "Work machine configuration built from nix-config's homeModules";
        welcomeText = ''
          Set username in flake.nix and your details in home.nix, then:
            git init && git add -A
            nix run home-manager -- switch --flake .
        '';
      };

      formatter = forAllSystems (system: (pkgsFor system).nixfmt-tree);

      # Local packages not in nixpkgs, available to modules as pkgs.<name>.
      overlays.default = final: _prev: {
        cship = final.callPackage ./pkgs/cship.nix { };
      };

      # `nix build .#cship` tests a version bump without a full switch.
      packages = forAllSystems (system: {
        inherit (pkgsFor system) cship;
      });

      # `home-manager switch` picks "$USER@$(hostname)", then "$USER".
      homeConfigurations = lib.mapAttrs (_: self.lib.mkHome) homes // {
        curantes = self.homeConfigurations."curantes@purple";
      };

      # `nix flake check` builds every configuration, so a change made for
      # one machine can't silently break another or the template.
      checks = forAllSystems (
        system:
        lib.mapAttrs' (
          name: _: lib.nameValuePair "home-${name}" self.homeConfigurations.${name}.activationPackage
        ) (lib.filterAttrs (_: home: home.system == system) homes)
        // lib.optionalAttrs (system == "x86_64-linux") {
          generic = generic.activationPackage;
        }
      );
    };
}
