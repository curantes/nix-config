# Checks that a home configuration's direnv setup (programs/shell.nix) keeps
# agents that can write to a repository out of the host's shell: with the
# real direnv and nix-direnv, the cache must be outside the project, and a
# flake must not load before `nix-direnv-reload`.
{
  lib,
  runCommand,
  direnv,
}:
name: home:
runCommand "direnv-${lib.replaceStrings [ "@" ] [ "-" ] name}" { nativeBuildInputs = [ direnv ]; }
  ''
    export HOME=$PWD/home XDG_CONFIG_HOME=${home.activationPackage}/home-files/.config
    mkdir -p "$HOME" project/.direnv
    cd project
    echo 'export LAYOUT=$(direnv_layout_dir) MANUAL=$_nix_direnv_manual_reload' > .envrc
    direnv allow
    layout=$(direnv exec . printenv LAYOUT)
    case $layout in
      "$HOME/.cache/direnv/layouts/project-"????????????????) ;;
      *) echo "direnv's cache is at '$layout'" >&2; exit 1 ;;
    esac
    [[ $(direnv exec . printenv MANUAL) == 1 ]] || { echo "manual reload is off" >&2; exit 1; }
    touch $out
  ''
