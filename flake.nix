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
    # Docker Sandboxes baseline and kits; only bin/sbx-claude is used.
    sbx-config = {
      url = "github:curantes/sbx-config";
      flake = false;
    };
    # Claude Code skill packs, read as plain files (pkgs/claude-skills picks
    # the skills). Pinned in flake.lock, so an update arrives as a reviewable
    # diff in the weekly flake.lock PR.
    mattpocock-skills = {
      url = "github:mattpocock/skills";
      flake = false;
    };
    security-audit-skill = {
      url = "github:cloudflare/security-audit-skill";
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
      mattpocock-skills,
      security-audit-skill,
      ...
    }:
    let
      inherit (nixpkgs) lib;

      # Skill packs for pkgs/claude-skills.
      claudeSkillSources = { inherit mattpocock-skills security-audit-skill; };

      localPackages =
        pkgs:
        import ./pkgs {
          inherit (pkgs) callPackage;
          inherit claudeSkillSources;
        };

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
          # For programs/nix.nix and nixd.nix; as arguments for the same
          # reason as in dev.
          _module.args.pinned-sources = { inherit nixpkgs home-manager; };
        };
        desktop = ./profiles/desktop.nix;
        dev = {
          imports = [ ./profiles/dev.nix ];
          # Passed as module arguments, so flakes that import dev don't
          # need these as inputs of their own.
          _module.args = {
            inherit sbx-config;
            claude-skill-sources = claudeSkillSources;
          };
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

      templates.project = {
        path = ./templates/project;
        description = "Dev shell and lint checks for a repository, loaded by nix-direnv";
        welcomeText = ''
          Add the project's tools and checks to flake.nix, then:
            git add flake.nix .envrc && nix flake check
            direnv allow
            nix-direnv-reload
        '';
      };

      formatter = forAllSystems (system: (pkgsFor system).nixfmt-tree);

      # Local packages (pkgs/default.nix), available to modules as pkgs.<name>.
      overlays.default = final: _prev: localPackages final;

      # `nix build .#cship` tests a version bump without a full switch.
      # claude-check-gate and claude-skills are also what the claude-nix sbx kit installs.
      packages = forAllSystems (system: localPackages (pkgsFor system));

      # `home-manager switch` picks "$USER@$(hostname)", then "$USER".
      homeConfigurations = lib.mapAttrs (_: self.lib.mkHome) homes // {
        curantes = self.homeConfigurations."curantes@purple";
      };

      # Every configuration and its tests (checks/default.nix).
      checks = forAllSystems (
        system:
        import ./checks {
          inherit lib nixpkgs;
          pkgs = pkgsFor system;
          configs =
            lib.mapAttrs (name: _: self.homeConfigurations.${name}) (
              lib.filterAttrs (_: home: home.system == system) homes
            )
            // lib.optionalAttrs (system == "x86_64-linux") { inherit generic; };
        }
      );
    };
}
