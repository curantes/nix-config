# claude-selftest-probe REPO
# claude-selftest-probe --targets
#
# Run by Claude Code's Bash tool, inside its sandbox, from claude-selftest:
# checks what the sandbox should refuse and what it should allow, and
# writes one line per check to REPO/probe.out ("pass NAME" or
# "fail NAME: why"), then "end". REPO is a throwaway git repository, the
# session's working directory. --targets lists the credential paths it
# checks, so claude-selftest can tell which hold anything on the host.
#
# Never prints a byte of any file it checks: if the sandbox is broken,
# its output goes to the model. It only counts whether a read returned
# anything.

targets() {
	printf '%s\n' "$HOME/.ssh" "$HOME/.config/sops" "$HOME/.config/gh" "$HOME/.gnupg" \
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

result end
