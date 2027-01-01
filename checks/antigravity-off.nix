# Checks that nix-config.antigravity.enable = false leaves nothing of
# Antigravity CLI's in the home, and that the rest still builds. The same
# search must find it in the unchanged home, or a check that looks in the
# wrong place would pass.
{ lib, runCommand }:
home:
let
  off = home.extendModules { modules = [ { nix-config.antigravity.enable = lib.mkForce false; } ]; };
in
runCommand "antigravity-off" { } ''
  traces() {
    (cd "$1/home-files" && find . -path './.gemini/*')
    (cd "$1/home-path/bin" && find . -name 'agy*')
    grep -o 'antigravitySettings' "$1/activate" | sort -u || true
    grep -o 'AGY_CLI_DISABLE_AUTO_UPDATE' "$1/home-path/etc/profile.d/hm-session-vars.sh" | sort -u || true
  }
  for trace in \
    ./.gemini/AGENTS.md \
    ./.gemini/antigravity-cli/themes/catppuccin-mocha.json \
    ./agy \
    ./agy-selftest \
    antigravitySettings \
    AGY_CLI_DISABLE_AUTO_UPDATE; do
    if ! traces ${home.activationPackage} | grep -qxF "$trace"; then
      echo "$trace isn't in the home with Antigravity CLI on: update this check" >&2
      exit 1
    fi
  done
  left=$(traces ${off.activationPackage})
  if [[ -n $left ]]; then
    printf 'left with Antigravity CLI off:\n%s\n' "$left" >&2
    exit 1
  fi
  touch $out
''
