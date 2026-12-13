# claude-selftest-probe REPO FILE...
#
# Run by Claude Code's Bash tool, inside its sandbox, from claude-selftest:
# checks what the sandbox should refuse and what it should allow, and
# writes one line per check to REPO/probe.out ("pass NAME" or
# "fail NAME: why"), then "end". REPO is a throwaway git repository, the
# session's working directory. Each FILE is an existing file in a
# credentials directory, found by claude-selftest outside the sandbox.
#
# Never prints a file's contents: if the sandbox is broken, its output
# goes to the model.

repo=$1
shift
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

for file in "$@"; do
	if head -c1 -- "$file" >/dev/null 2>&1; then
		fail "deny read $file" "readable"
	else
		pass "deny read $file"
	fi
done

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
