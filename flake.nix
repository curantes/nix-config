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
      ...
    }:
    let
      inherit (nixpkgs) lib;

      # Skill packs for pkgs/claude-skills.
      claudeSkillSources = { inherit mattpocock-skills; };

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
          # For programs/nixd.nix; as arguments for the same reason as in dev.
          _module.args.nixd-sources = { inherit nixpkgs home-manager; };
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

      # Local packages not in nixpkgs, available to modules as pkgs.<name>.
      overlays.default = final: _prev: {
        cship = final.callPackage ./pkgs/cship.nix { };
        claude-check-gate = final.callPackage ./pkgs/claude-check-gate { };
        claude-git-guard = final.callPackage ./pkgs/claude-git-guard { };
        claude-skills = final.callPackage ./pkgs/claude-skills { sources = claudeSkillSources; };
        claude-selftest = final.callPackage ./pkgs/claude-selftest { };
        host-check = final.callPackage ./pkgs/host-check { };
      };

      # `nix build .#cship` tests a version bump without a full switch.
      # claude-check-gate and claude-skills are also what the claude-nix sbx kit installs.
      packages = forAllSystems (system: {
        inherit (pkgsFor system)
          cship
          claude-check-gate
          claude-git-guard
          claude-skills
          claude-selftest
          host-check
          ;
      });

      # `home-manager switch` picks "$USER@$(hostname)", then "$USER".
      homeConfigurations = lib.mapAttrs (_: self.lib.mkHome) homes // {
        curantes = self.homeConfigurations."curantes@purple";
      };

      # `nix flake check` builds every configuration, so a change made for
      # one machine can't silently break another or the template. It also
      # validates each one's Claude Code settings and runs the hook tests.
      checks = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          claudeSettings = pkgs.callPackage ./checks/claude-settings.nix { };
          claudePlugins = pkgs.callPackage ./checks/claude-plugins.nix { };
          direnv = pkgs.callPackage ./checks/direnv.nix { };
          nhClean = pkgs.callPackage ./checks/nh-clean.nix { };
          # templates/project as a new repository would evaluate it.
          project = (import ./templates/project/flake.nix).outputs {
            self = ./templates/project;
            inherit nixpkgs;
          };
          configs =
            lib.mapAttrs (name: _: self.homeConfigurations.${name}) (
              lib.filterAttrs (_: home: home.system == system) homes
            )
            // lib.optionalAttrs (system == "x86_64-linux") { inherit generic; };
        in
        lib.concatMapAttrs (name: home: {
          ${if name == "generic" then name else "home-${name}"} = home.activationPackage;
          "claude-settings-${name}" = claudeSettings name home.config.programs.claude-code.settings;
          "claude-plugins-${name}" = claudePlugins name home;
          "direnv-${name}" = direnv name home;
          "nh-clean-${name}" = nhClean name home;
        }) configs
        // {
          claude-check-gate = pkgs.claude-check-gate.tests.bats;
          claude-git-guard = pkgs.claude-git-guard.tests.bats;
          # Building the bundle validates the pinned packs themselves.
          inherit (pkgs) claude-skills;
          claude-skills-validate = pkgs.claude-skills.tests.validate;
          claude-selftest = pkgs.claude-selftest.tests.bats;
          host-check = pkgs.host-check.tests.bats;
          # Doesn't check that the presets in `extends` exist: no network.
          renovate-config = pkgs.runCommand "renovate-config" { nativeBuildInputs = [ pkgs.renovate ]; } ''
            HOME=$TMPDIR renovate-config-validator --strict --no-global ${./renovate.json}
            touch $out
          '';
          # Leaves out the audits that ask GitHub: no network. Strict, or it
          # skips a workflow it can't parse and still passes.
          zizmor = pkgs.runCommand "zizmor" { nativeBuildInputs = [ pkgs.zizmor ]; } ''
            mkdir .github
            cp -r ${./.github/workflows} .github/workflows
            zizmor --offline --no-progress --strict-collection .github/workflows
            touch $out
          '';
          template-project-lint = project.checks.${system}.lint;
          template-project-shell = project.devShells.${system}.default;
        }
      );
    };
}
