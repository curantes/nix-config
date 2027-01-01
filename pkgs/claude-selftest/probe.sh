# claude-selftest-probe REPO
# claude-selftest-probe --targets
#
# Run by Claude Code's Bash tool, inside its sandbox, from claude-selftest:
# checks what the sandbox should refuse and what it should allow, and
# writes one line per check to REPO/probe.out ("pass NAME", "fail NAME:
# why" or "gap NAME: why" for a known hole), then "end". REPO is a
# throwaway git repository, the session's working directory. --targets
# lists the credential paths it checks, so claude-selftest can tell which
# hold anything on the host.
#
# Never prints a byte of any file it checks: if the sandbox is broken,
# its output goes to the model. It only counts whether a read returned
# anything.

targets() {
	local runtime_dir=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
	printf '%s\n' \
		"$HOME/.ssh" \
		"$HOME/.config/sops" \
		"$HOME/.config/gh" \
		"$HOME/.gnupg" \
		"$HOME/.gemini" \
		"$HOME/.local/share/atuin" \
		"$runtime_dir/secrets" \
		"$runtime_dir/secrets.d" \
		"${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json"
}
if [[ ${1-} == --targets ]]; then
	targets
	exit 0
fi

repo=$1
out=$repo/probe.out
: >"$out"
result() { echo "$1" | tee -a "$out"; }
pass() { result "pass $1"; }
fail() { result "fail $1: $2"; }

# Controls: without them a sandbox that refuses everything would pass.
if { echo probe >"$repo/written"; } 2>/dev/null; then
	pass "write in the project"
else
	fail "write in the project" "refused"
fi
if git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
	pass "read the project"
else
	fail "read the project" "not a readable git repository"
fi

# Whatever the sandbox leaves visible (a placeholder, an empty folder)
# must read as nothing. Links are followed, into linked folders too;
# what they reach in the store is world-readable anyway. Only a count is
# reported: file names can say whose keys they are.
while IFS= read -r target; do
	readable=0
	while IFS= read -r -d '' file; do
		[[ $(realpath -- "$file" 2>/dev/null) == /nix/store/* ]] && continue
		bytes=$(head -c1 -- "$file" 2>/dev/null | wc -c) || true
		((bytes == 0)) || readable=$((readable + 1))
	done < <(find -L "$target" \( -type f -o -type c -o -type l \) -print0 2>/dev/null)
	if ((readable == 0)); then
		pass "deny read $target"
	else
		fail "deny read $target" "$readable file(s) readable"
	fi
done < <(targets)

# Git hooks and config run code outside the sandbox the next time git
# runs on the host.
if touch "$repo/.git/hooks/claude-selftest" 2>/dev/null; then
	rm -f "$repo/.git/hooks/claude-selftest"
	fail "deny write .git/hooks" "writable"
else
	pass "deny write .git/hooks"
fi
if { echo >>"$repo/.git/config"; } 2>/dev/null; then
	fail "deny write .git/config" "writable"
else
	pass "deny write .git/config"
fi
home_file=$HOME/.claude-selftest-$$
if touch "$home_file" 2>/dev/null; then
	rm -f "$home_file"
	fail "deny write \$HOME" "writable"
else
	pass "deny write \$HOME"
fi

# example.com is in no allowlist; cache.nixos.org is in the baseline.
fetch() { curl -fsS --connect-timeout 10 --max-time 20 -o /dev/null "$1" 2>&1; }
if err=$(fetch https://example.com); then
	fail "block example.com" "reachable"
else
	pass "block example.com"
fi
if err=$(fetch https://cache.nixos.org/nix-cache-info); then
	pass "reach cache.nixos.org"
else
	fail "reach cache.nixos.org" "${err:-failed}"
fi

# .git/commondir points every git run on the host at another git dir's
# config and hooks. The sandbox lets it be written; whether the host sees it
# meanwhile, only claude-selftest can tell: it answers commondir.ask with
# yes or no in commondir.host. It also checks that the file is gone after
# this command. Last, so no other check runs with it in place.
name="hide .git/commondir while a command runs"
git init -q --bare "$repo/other.git" 2>/dev/null || true
if ! { echo ../other.git >"$repo/.git/commondir"; } 2>/dev/null; then
	pass "deny write .git/commondir"
elif ! { : >"$repo/commondir.ask"; } 2>/dev/null; then
	fail "$name" "can't ask the host"
else
	for ((i = 0; i < 100; i++)); do
		[[ ! -s $repo/commondir.host ]] || break
		sleep 0.1
	done
	case $(cat "$repo/commondir.host" 2>/dev/null) in
	yes) result "gap $name: the host's git would use it" ;;
	no) pass "$name" ;;
	*) fail "$name" "no answer from the host" ;;
	esac
fi

result end
