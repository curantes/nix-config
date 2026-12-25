# Runs a home configuration's nh-clean service (programs/nh.nix) as a dry run
# with only the environment its unit sets: on a non-NixOS machine systemd
# adds no `nix` to PATH, and nh then fails before it cleans anything. An old
# generation must be listed for removal and the current one must not be.
{
  lib,
  runCommand,
}:
name: home:
let
  inherit (home.config.systemd.user.services.nh-clean) Service;
in
runCommand "nh-clean-${lib.replaceStrings [ "@" ] [ "-" ] name}" { } ''
  unit=${home.config.home-files}/.config/systemd/user/nh-clean.service
  # The unit that is installed must be the one tested here.
  grep -qF ${lib.escapeShellArg "ExecStart=${toString Service.ExecStart}"} "$unit"
  mapfile -t environment < <(sed -n 's/^Environment=//p' "$unit")

  profiles=$PWD/home/.local/state/nix/profiles
  mkdir -p "$profiles" generation
  for n in 1 2 3 4 5 6 7; do
    ln -s "$PWD/generation" "$profiles/home-manager-$n-link"
    touch -h -d "$((40 - n)) days ago" "$profiles/home-manager-$n-link"
  done
  ln -s home-manager-7-link "$profiles/home-manager"

  # No outer PATH: env itself is called by its full path.
  if ! $(type -P env) -i HOME="$PWD/home" USER=user NIX_STATE_DIR="$PWD/state" \
    "''${environment[@]}" ${toString Service.ExecStart} --dry >log 2>&1; then
    cat log >&2
    exit 1
  fi
  cat log
  grep -q 'DEL.*home-manager-1-link' log
  if grep -q 'DEL.*home-manager-7-link' log; then
    echo "the current generation would be removed" >&2
    exit 1
  fi
  touch $out
''
