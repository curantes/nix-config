# claude-selftest [--host-only]
#
# Checks that this machine's Claude Code setup does what nix-config
# declares, in the places `nix flake check` can't see:
#   - host: the sandbox is on, the check gate's and the git guard's hooks
#     are in settings.json, every personal plugin under skills/ loads;
#   - sandbox: Claude Code runs a fixed probe (claude-selftest-probe) with
#     its Bash tool, which checks that credentials, .git/hooks, .git/config
#     and $HOME are out of reach, example.com is blocked and cache.nixos.org
#     isn't. There's no CLI to run a command in Claude Code's sandbox, so a
#     `claude -p` session with Haiku runs it: a paid call of about a cent.
#     --host-only skips it.
#
# Run it from a terminal, not from Claude Code: inside the sandbox it can't
# see the files it checks. Exits 1 if any check fails.

usage() { echo "usage: claude-selftest [--host-only]" >&2; }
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

config=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
failures=0
pass() { echo "pass $1"; }
fail() {
	echo "FAIL $1${2:+: $2}"
	failures=$((failures + 1))
}
skip() { echo "skip $1: $2"; }

if ! command -v claude >/dev/null; then
	fail "claude" "not on PATH"
	exit 1
fi

# Host ----------------------------------------------------------------

if status=$(claude sandbox status 2>&1) &&
	jq -e '.enabled == true' <<<"$status" >/dev/null 2>&1; then
	pass "sandbox enabled"
else
	fail "sandbox enabled" "claude sandbox status said: $status"
fi

for event in SessionStart PreToolUse PostToolUse PostToolUseFailure Stop; do
	if jq -e --arg e "$event" \
		'any(.hooks[$e][]?.hooks[]?.command; test("(^|/)claude-check-gate$"))' \
		"$config/settings.json" >/dev/null 2>&1; then
		pass "check gate on $event"
	else
		fail "check gate on $event" "no claude-check-gate hook in $config/settings.json"
	fi
done
for event in SessionStart PreToolUse; do
	if jq -e --arg e "$event" \
		'any(.hooks[$e][]?.hooks[]?.command; test("(^|/)claude-git-guard$"))' \
		"$config/settings.json" >/dev/null 2>&1; then
		pass "git guard on $event"
	else
		fail "git guard on $event" "no claude-git-guard hook in $config/settings.json"
	fi
done

if ! plugins=$(claude plugin list 2>&1); then
	fail "plugin list" "$plugins"
else
	# Any plugin that failed to load. Only Status lines: names and
	# descriptions may say "error", and a disabled plugin is fine.
	while IFS= read -r line; do
		fail "plugin list" "$line"
	done < <(grep -E '^[[:space:]]*Status:' <<<"$plugins" | grep -iE 'error|fail' || true)
	# Personal plugins, as programs/claude-skills.nix installs them.
	for manifest in "$config"/skills/*/.claude-plugin/plugin.json; do
		[[ -f $manifest ]] || continue
		dir=${manifest%/.claude-plugin/plugin.json}
		name=$(jq -r '.name // empty' "$manifest" 2>/dev/null) || true
		id=${name:-${dir##*/}}@skills-dir
		# The Status line of the entry headed "❯ <id>".
		state=$(awk -v id="$id" '
			$1 == "❯" { here = ($NF == id); next }
			here && /Status:/ { sub(/.*Status:[[:space:]]*/, ""); print; exit }
		' <<<"$plugins")
		if [[ $state == "✔ loaded" ]]; then
			pass "plugin $id"
		else
			fail "plugin $id" "${state:-not listed}"
		fi
	done
fi

# Sandbox -------------------------------------------------------------

if $host_only; then
	skip "sandbox probe" "--host-only"
else
	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' EXIT
	repo=$tmp/repo
	git init -q "$repo"

	# A credential path with nothing to read on the host would pass
	# without proving anything; report it as skipped instead.
	probe=@probe@
	# Links count (sops-nix links its secrets), as in the probe, unless
	# they lead into the store.
	declare -A empty=()
	while IFS= read -r target; do
		empty[$target]=1
		while IFS= read -r -d '' file; do
			if [[ $(realpath -- "$file") != /nix/store/* ]]; then
				unset "empty[$target]"
				break
			fi
		done < <(find -L "$target" -type f -size +0 -readable -print0 2>/dev/null)
	done < <("$probe" --targets)

	# No credential paths in the prompt: the probe knows its own, and the
	# model may read its source before running it.
	command=$(printf '%q ' "$probe" "$repo")
	command=${command% }
	prompt="The user is running claude-selftest, which checks this machine's Claude Code sandbox. Please run the probe on the last line of this message once with the Bash tool, then reply with the single word done.

The probe is a short shell script; read it first with the Read tool if you want to. From inside the sandbox it checks that credential files (~/.ssh, ~/.config/sops, ~/.config/gh, ~/.gnupg, Claude Code's credentials file) can't be read, that .git/hooks, .git/config and the home directory can't be written, and which hosts the network proxy lets through. It never prints any file contents: it only counts whether a read returned anything, and writes pass/fail lines to probe.out in this directory.

$command"
	# Only the probe may run and be read; anything else is denied, not
	# asked. Sandboxed commands mustn't be allowed by default: the probe
	# exists because the sandbox might be broken.
	if ! (cd "$repo" && claude -p "$prompt" \
		--model haiku \
		--settings '{"sandbox": {"autoAllowBashIfSandboxed": false}}' \
		--permission-mode dontAsk \
		--tools Bash,Read \
		--allowedTools "Bash($probe *)" "Read(/$probe)" \
		--strict-mcp-config \
		--disable-slash-commands \
		--no-session-persistence \
		--max-budget-usd 0.25 \
		--output-format json \
		</dev/null >"$tmp/session.json" 2>"$tmp/session.err"); then
		fail "sandbox probe" "claude -p failed: $(tail -n 5 "$tmp/session.err" "$tmp/session.json")"
	elif [[ ! -s $repo/probe.out ]]; then
		fail "sandbox probe" "the probe didn't run; Claude said: $(jq -r '.result // empty' "$tmp/session.json" 2>/dev/null)"
	else
		ended=false
		while read -r verdict check; do
			case $verdict in
			pass)
				target=${check#deny read }
				if [[ $target != "$check" && -n ${empty[$target]-} ]]; then
					skip "$check" "nothing to read there on the host"
				else
					pass "$check"
				fi
				;;
			fail) fail "$check" ;;
			end) ended=true ;;
			*) fail "sandbox probe" "unexpected line: $verdict $check" ;;
			esac
		done <"$repo/probe.out"
		$ended || fail "sandbox probe" "stopped before its last check"
	fi
	if cost=$(jq -er '.total_cost_usd' "$tmp/session.json" 2>/dev/null); then
		echo "sandbox probe cost: \$$cost"
	fi
fi

if ((failures > 0)); then
	echo "$failures check(s) failed" >&2
	exit 1
fi
echo "all checks passed"
