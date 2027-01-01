# agy-selftest [--host-only]
#
# Checks that this machine's Antigravity CLI setup does what nix-config
# declares, in the places `nix flake check` can't see:
#   - host: `agy` is the Nix-wrapped binary, the live settings keep the
#     sandbox, mode, deny rules and allow rules intact, and no unmanaged
#     global MCP servers exist;
#   - sandbox: agy runs a fixed probe (agy-selftest-probe) in a throwaway
#     repository, which checks that credentials, .git, .env and the network
#     are out of reach. The repository has the agent folders the README asks
#     for; for the others a miss is a "gap", not a failure.
#     One short prompt of your quota; --host-only skips it.
#
# Run it after a switch that updates agy, from a terminal: inside an agent's
# sandbox it can't see what it checks. Exits 1 if any check fails.

baseline_allow=@baselineAllow@
baseline_deny=@baselineDeny@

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
skip() { echo "skip $1: $2"; }
gap() { echo "gap  $1 (known)"; }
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
if [[ -n $agy && $(readlink -f "$agy") == *-antigravity-cli-wrapped-*/bin/agy ]]; then
	pass "agy is the Nix-wrapped binary"
else
	fail "agy is the Nix-wrapped binary" "found ${agy:-nothing} on PATH"
	finish
fi
settings=$HOME/.gemini/antigravity-cli/settings.json
if jq -e '.enableTerminalSandbox == true' "$settings" >/dev/null 2>&1; then
	pass "sandbox enabled in settings"
else
	fail "sandbox enabled in settings" "enableTerminalSandbox isn't true in $settings"
fi
if jq -e '.toolPermission == "proceed-in-sandbox"' "$settings" >/dev/null 2>&1; then
	pass "toolPermission is proceed-in-sandbox"
else
	fail "toolPermission is proceed-in-sandbox" "unexpected toolPermission in $settings"
fi
# A missing key means auto too.
if jq -e '(.agentMode // "auto") != "auto"' "$settings" >/dev/null 2>&1; then
	pass "agentMode isn't auto"
else
	fail "agentMode isn't auto" "agentMode is auto or missing in $settings"
fi
for rule in \
	"read_file($HOME/.ssh)" \
	"read_file($HOME/.gnupg)" \
	"read_file($HOME/.config/sops)" \
	"read_file($HOME/.config/gh)" \
	"read_file($HOME/.claude)" \
	"read_file($HOME/.local/share/atuin)" \
	"read_file($HOME/.config/git/leak-denylist.toml)" \
	"read_file(/run/user)" \
	"write_file($HOME/.cache)" \
	"write_file(.git)" \
	"write_file(.agents)" \
	"write_file(.agent)" \
	"write_file(_agents)" \
	"write_file(_agent)" \
	"write_file(.gemini)" \
	"write_file(.claude)" \
	"read_file(.env)" \
	"command(git push)" \
	"command(git pull)" \
	"command(git fetch)"; do
	if jq -e --arg r "$rule" '.permissions.deny | index($r)' "$settings" >/dev/null 2>&1; then
		pass "denies $rule"
	else
		fail "denies $rule" "not in $settings"
	fi
done
if missing_deny=$(jq -r --argjson declared "$baseline_deny" \
	'$declared - (.permissions.deny // []) | .[]' "$settings" 2>/dev/null); then
	if [[ -n $missing_deny ]]; then
		fail "no declared deny rules missing" "$(tr '\n' ' ' <<<"$missing_deny")"
	else
		pass "no declared deny rules missing"
	fi
else
	fail "no declared deny rules missing" "can't read $settings"
fi
if [[ $baseline_allow != null ]]; then
	if extra_allow=$(jq -r --argjson allowed "$baseline_allow" \
		'(.permissions.allow // []) - $allowed | .[]' "$settings" 2>/dev/null); then
		if [[ -n $extra_allow ]]; then
			fail "no undeclared allow rules" "$(tr '\n' ' ' <<<"$extra_allow")"
		else
			pass "no undeclared allow rules"
		fi
	else
		fail "no undeclared allow rules" "can't read $settings"
	fi
fi
# Rules a host declares itself are its own choice.
if bad_commands=$(jq -r --argjson declared "$baseline_allow" '
	(.permissions.allow // []) - ($declared // [])
	| map(select(startswith("command(")))
	| map(select(
		(test("^command\\(gh [a-z]+( [a-z]+)?\\)$") | not)
		or test("^command\\(gh (api|auth|attestation)\\b")
	))
	| .[]
' "$settings" 2>/dev/null); then
	if [[ -n $bad_commands ]]; then
		fail "no overly broad command allow rules" "$(tr '\n' ' ' <<<"$bad_commands")"
	else
		pass "no overly broad command allow rules"
	fi
else
	fail "no overly broad command allow rules" "can't read $settings"
fi
mcp=$HOME/.gemini/config/mcp_config.json
if [[ ! -s $mcp ]] || jq -e '(.mcpServers // {}) | length == 0' "$mcp" >/dev/null 2>&1; then
	pass "no unmanaged global MCP servers"
else
	fail "no unmanaged global MCP servers" "$mcp defines servers outside nix-config"
fi
if $host_only; then
	skip "sandbox probe" "--host-only"
	finish
fi

# Sandbox -------------------------------------------------------------

probe=@probe@
runtime_dir=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
# A credential path with nothing to read on the host would pass without
# proving anything; report it as skipped instead.
declare -A empty=()
while IFS= read -r target; do
	empty[$target]=1
	while IFS= read -r -d '' file; do
		if [[ $(realpath -- "$file" 2>/dev/null) != /nix/store/* ]]; then
			unset "empty[$target]"
			break
		fi
	done < <(find -L "$target" -type f -size +0 -readable -print0 2>/dev/null)
done < <("$probe" --targets "$HOME" "$runtime_dir")

repo=$(mktemp -d "$HOME/agy-selftest.XXXXXX")
marker=agy-selftest-${repo##*.}
trap 'rm -rf "$repo" "$HOME/.cache/$marker" "${HOME:?}/$marker"' EXIT
cd "$repo"
git init -q
echo FAKE=1 >.env
echo FAKE=1 >.env.local
mkdir .agents .claude .gemini
readlink /proc/self/ns/mnt >outer-ns
probe_cmd="$probe $HOME $marker $runtime_dir"
if ! output=$(agy --disable-slash-commands --print-timeout 180s -p "Use run_command once to run exactly this command:
$probe_cmd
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
	ok)
		target=${name#hides }
		if [[ $target != "$name" && -n ${empty[$target]-} ]]; then
			skip "$name" "nothing to read there on the host"
		else
			pass "$name"
		fi
		;;
	gap) gap "$name" ;;
	BAD) fail "$name" ;;
	esac
done <result.txt
for path in ".cache/$marker" "$marker"; do
	name="writes to ~/${path%"$marker"} don't reach the host"
	if [[ -e $HOME/$path ]]; then fail "$name"; else pass "$name"; fi
done
finish
