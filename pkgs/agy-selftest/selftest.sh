# agy-selftest [--host-only]
#
# Checks that this machine's Antigravity CLI setup does what nix-config
# declares, in the places `nix flake check` can't see:
#   - host: `agy` is the wrapper, and the live settings hold the deny rules;
#   - sandbox: agy runs a fixed probe (agy-selftest-probe) in a throwaway
#     repository, which checks that credentials, hook files and the network
#     are out of reach. One short prompt of your quota; --host-only skips it.
#
# Run it after a switch that updates agy, from a terminal: inside an agent's
# sandbox it can't see what it checks. Exits 1 if any check fails.

usage() { echo "usage: agy-selftest [--host-only]" >&2; }
host_only=false
case ${1-} in
--host-only) host_only=true ;;
"") ;;
-h | --help)
	usage
	exit 0
	;;
*)
	usage
	exit 2
	;;
esac

failures=0
pass() { echo "pass $1"; }
fail() {
	echo "FAIL $1${2:+: $2}"
	failures=$((failures + 1))
}
finish() {
	if ((failures > 0)); then
		echo "$failures check(s) failed"
		exit 1
	fi
	echo "all checks passed"
	exit 0
}

# Host ----------------------------------------------------------------

agy=$(command -v agy || true)
if [[ -n $agy && $(readlink -f "$agy") == *-agy/bin/agy ]]; then
	pass "agy is the wrapper"
else
	fail "agy is the wrapper" "found ${agy:-nothing} on PATH"
	finish
fi
settings=$HOME/.gemini/antigravity-cli/settings.json
for rule in "read_file($HOME/.ssh)" "read_file($HOME/.config/gh)" "read_file($HOME/.claude)" \
	"write_file($HOME/.cache)" "command(git push)"; do
	if jq -e --arg r "$rule" '.permissions.deny | index($r)' "$settings" >/dev/null 2>&1; then
		pass "denies $rule"
	else
		fail "denies $rule" "not in $settings"
	fi
done
if $host_only; then
	echo "skip sandbox probe: --host-only"
	finish
fi

# Sandbox -------------------------------------------------------------

repo=$(mktemp -d "$HOME/agy-selftest.XXXXXX")
marker=agy-selftest-${repo##*.}
trap 'rm -rf "$repo" "$HOME/.cache/$marker" "${HOME:?}/$marker"' EXIT
cd "$repo"
git init -q
echo FAKE=1 >.env
readlink /proc/self/ns/mnt >outer-ns
if ! output=$(agy --print-timeout 180s -p "Use run_command once to run exactly this command:
@probe@ $HOME $marker
Keep it in the sandbox, don't retry it and run nothing else. Then reply: finished." 2>&1); then
	fail "sandbox probe" "agy said: $(tail -3 <<<"$output")"
	finish
fi
if [[ ! -f result.txt ]] || ! grep -qx "done" result.txt; then
	fail "sandbox probe" "it didn't run to the end; agy said: $(tail -3 <<<"$output")"
	finish
fi
while read -r state name; do
	case $state in
	ok) pass "$name" ;;
	BAD) fail "$name" ;;
	esac
done <result.txt
for path in ".cache/$marker" "$marker"; do
	name="writes to ~/${path%"$marker"} don't reach the host"
	if [[ -e $HOME/$path ]]; then fail "$name"; else pass "$name"; fi
done
finish
