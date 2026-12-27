{
  description = "Dev shell and checks";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      # What the checks run, in the dev shell too.
      linters = pkgs: [
        pkgs.actionlint
        pkgs.shellcheck
        pkgs.zizmor
      ];
    in
    {
      # No shellHook: direnv would run it on the host.
      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShellNoCC {
          packages = linters pkgs ++ [
            # The project's own tools, e.g. pkgs.jq
          ];
        };
      });

      # Run by `nix flake check`. No network, and only files git tracks.
      checks = forAllSystems (pkgs: {
        lint = pkgs.runCommand "lint" { nativeBuildInputs = linters pkgs; } ''
          cp -r ${self} src
          chmod -R u+w src
          cd src
          # actionlint reads its config and checks local actions and
          # reusable workflows only where it finds a .git.
          mkdir .git
          find . -name '*.sh' -type f -exec shellcheck {} +
          if [ -d .github/workflows ]; then
            actionlint
            # Leaves out the audits that ask GitHub: no network. Strict, or
            # it skips a workflow it can't parse and still passes.
            zizmor --offline --no-progress --strict-collection .github/workflows
          fi
          touch $out
        '';
      });
    };
}
