# What `nix flake check` builds for one system: every configuration, so a
# change made for one machine can't silently break another or the template,
# plus the checks of each one's settings, the hook tests and the linters.
{
  lib,
  # nixpkgs with the flake's overlay, and the flake input itself.
  pkgs,
  nixpkgs,
  # Home configurations of this system, by name. "generic" is
  # templates/work with placeholders.
  configs,
}:
let
  inherit (pkgs.stdenv.hostPlatform) system;
  antigravityOff = pkgs.callPackage ./antigravity-off.nix { };
  antigravitySettings = pkgs.callPackage ./antigravity-settings.nix { };
  claudeSettings = pkgs.callPackage ./claude-settings.nix { };
  claudeOff = pkgs.callPackage ./claude-off.nix { };
  claudePlugins = pkgs.callPackage ./claude-plugins.nix { };
  direnv = pkgs.callPackage ./direnv.nix { };
  nhClean = pkgs.callPackage ./nh-clean.nix { };
  # templates/project as a new repository would evaluate it.
  project = (import ../templates/project/flake.nix).outputs {
    self = ../templates/project;
    inherit nixpkgs;
  };
  agyOnlyChecks =
    generic:
    let
      agyOnly = generic.extendModules {
        modules = [
          {
            nix-config.claude-code.enable = false;
            nix-config.antigravity = {
              enable = true;
              skills.enable = true;
            };
          }
        ];
      };
    in
    {
      agy-only = agyOnly.activationPackage;
      antigravity-settings-agy-only = antigravitySettings "agy-only" agyOnly;
      agy-only-no-claude = pkgs.runCommand "agy-only-no-claude" { } ''
        traces() {
          (cd "$1/home-files" && find . -path './.claude/*' -o -name cship.toml)
          (cd "$1/home-path/bin" && find . -name 'claude*')
          grep -o 'claudeCodeSettings' "$1/activate" | sort -u || true
        }
        left=$(traces ${agyOnly.activationPackage})
        if [[ -n $left ]]; then
          printf 'left with Claude Code off in agy-only:\n%s\n' "$left" >&2
          exit 1
        fi
        test -e ${agyOnly.activationPackage}/home-path/bin/sbx-claude
        test -e ${agyOnly.activationPackage}/home-path/bin/agy
        test -e ${agyOnly.activationPackage}/home-path/bin/agy-selftest
        touch $out
      '';
    };
in
lib.concatMapAttrs (
  name: home:
  {
    ${if name == "generic" then name else "home-${name}"} = home.activationPackage;
    "direnv-${name}" = direnv name home;
    "nh-clean-${name}" = nhClean name home;
  }
  // lib.optionalAttrs (home.config.nix-config.claude-code.enable or false) {
    "claude-settings-${name}" = claudeSettings name home.config.programs.claude-code.settings;
    "claude-plugins-${name}" = claudePlugins name home;
  }
  // lib.optionalAttrs (home.config.nix-config.antigravity.enable or false) {
    "antigravity-settings-${name}" = antigravitySettings name home;
  }
) configs
// lib.optionalAttrs (configs ? generic) (
  { claude-off = claudeOff configs.generic; } // agyOnlyChecks configs.generic
)
// lib.optionalAttrs (configs ? "curantes@purple") {
  antigravity-off = antigravityOff configs."curantes@purple";
}
// {
  agy-selftest = pkgs.agy-selftest.tests.bats;
  claude-check-gate = pkgs.claude-check-gate.tests.bats;
  claude-git-guard = pkgs.claude-git-guard.tests.bats;
  # Building the bundle validates the pinned packs themselves.
  inherit (pkgs) claude-skills;
  claude-skills-validate = pkgs.claude-skills.tests.validate;
  claude-selftest = pkgs.claude-selftest.tests.bats;
  host-check = pkgs.host-check.tests.bats;
  sbx-nightly = pkgs.sbx-nightly.tests.bats;
  # Claude Code's format hook only sees its Edit and Write tools, so files
  # changed with sed or by hand get here unformatted.
  nixfmt =
    let
      nixFiles = lib.fileset.toSource {
        root = ../.;
        fileset = lib.fileset.fileFilter (file: file.hasExt "nix") ../.;
      };
    in
    pkgs.runCommand "nixfmt-check" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
      find ${nixFiles} -name '*.nix' -exec nixfmt --check {} +
      touch $out
    '';
  # Doesn't check that the presets in `extends` exist: no network.
  renovate-config = pkgs.runCommand "renovate-config" { nativeBuildInputs = [ pkgs.renovate ]; } ''
    HOME=$TMPDIR renovate-config-validator --strict --no-global ${../renovate.json}
    touch $out
  '';
  # Leaves out the audits that ask GitHub: no network. Strict, or it
  # skips a workflow it can't parse and still passes.
  zizmor = pkgs.runCommand "zizmor" { nativeBuildInputs = [ pkgs.zizmor ]; } ''
    mkdir .github
    cp -r ${../.github/workflows} .github/workflows
    zizmor --offline --no-progress --strict-collection .github/workflows
    touch $out
  '';
  template-project-lint = project.checks.${system}.lint;
  template-project-shell = project.devShells.${system}.default;
}
