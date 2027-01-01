# Checks that nix-config.claude-code.enable = false leaves nothing of Claude
# Code's in the home, and that the rest still builds. The same search must
# find it in the unchanged home, or a check that looks in the wrong place
# would pass.
{ runCommand }:
home:
let
  off = home.extendModules { modules = [ { nix-config.claude-code.enable = false; } ]; };
in
runCommand "claude-off" { } ''
  # sbx-claude stays: it runs Claude Code in a VM, with its own settings.
  traces() {
    (cd "$1/home-files" && find . -path './.claude/*' -o -name cship.toml)
    (cd "$1/home-path/bin" && find . -name 'claude*')
    grep -o 'claudeCodeSettings' "$1/activate" | sort -u || true
  }
  for trace in ./.claude/CLAUDE.md ./.config/cship.toml ./claude-selftest claudeCodeSettings; do
    if ! traces ${home.activationPackage} | grep -qxF "$trace"; then
      echo "$trace isn't in the home with Claude Code on: update this check" >&2
      exit 1
    fi
  done
  left=$(traces ${off.activationPackage})
  if [[ -n $left ]]; then
    printf 'left with Claude Code off:\n%s\n' "$left" >&2
    exit 1
  fi
  test -e ${off.activationPackage}/home-path/bin/sbx-claude
  touch $out
''
