# sbx-nightly [--test-login]
#
# Updates flake.lock of a public repository and runs `nix flake check` on the
# result, all inside a Docker sandbox. If the update breaks the check, Claude
# tries to fix it there. Nothing is pushed: a report, and the fix as a Git
# bundle, end up in ~/.local/state/sbx-nightly, with a desktop notification
# when there is something to look at.
#
# The sandbox has no access to this machine's files, no GitHub credentials,
# and only a placeholder for the Claude token, which the sbx proxy swaps.
# What comes out of it is untrusted: this script never runs any of it.
#
# --test-login only creates the sandbox if needed and asks Claude for a word.
#
# Exits 1 when the job itself didn't work, which leaves a failed unit; an
# update that breaks the check is a result, not a failure.

repository='@repository@'
workload='@workload@'
kit='@kit@'
guest='@guest@'
# For the tests.
repository=${SBX_NIGHTLY_REPOSITORY:-$repository}
wait_step=${SBX_NIGHTLY_WAIT_STEP:-10}

name=nightly-$(basename "$repository" .git)
state=${XDG_STATE_HOME:-$HOME/.local/state}/sbx-nightly
date=$(date +%F)
branch=nightly/$date
report=$state/$date.md
log=$state/$date.log
bundle=$state/$date.bundle
marker=$state/sandbox
# Not a secret: it stands in for the token inside the sandbox.
placeholder=sk-ant-oat01-sbx-nightly-placeholder
# On top of the kit's hosts: what packages the binary cache doesn't have
# (Rust, Go), GitHub release downloads and the settings schema that
# checks/claude-settings.nix validates against need. Go's proxy redirects
# large modules to storage.googleapis.com.
hosts=raw.githubusercontent.com:443,static.crates.io:443,crates.io:443,index.crates.io:443,proxy.golang.org:443,storage.googleapis.com:443,sum.golang.org:443,release-assets.githubusercontent.com:443
# What the sandbox is made from: when this changes, it is replaced.
recipe="$workload $kit $hosts"
max_age_days=7
max_log=50000000 max_bundle=20000000 max_summary=20000

test_login=0
case ${1-} in
"") ;;
--test-login) test_login=1 ;;
*)
	echo "usage: sbx-nightly [--test-login]" >&2
	exit 2
	;;
esac

mkdir -p "$state"
exec 9>"$state/lock"
if ! flock -n 9; then
	echo "sbx-nightly: already running" >&2
	exit 1
fi

# The first call may start the sbx daemon, which must not inherit the lock.
sbx_() { sbx --no-input "$@" 9>&-; }

notify() {
	notify-send --app-name=sbx-nightly "$1" "$2" 9>&- ||
		echo "sbx-nightly: no notification: $1" >&2
}

fail() {
	echo "sbx-nightly: $*" >&2
	if ((!test_login)); then
		printf '# %s: the job failed\n\n%s\n\nLog: %s\n' "$date" "$*" "$log" >"$report"
		notify "Nightly job failed" "$*"
	fi
	exit 1
}

# Text from the sandbox, without what a terminal could act on.
plain() { LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C sed 's/\xc2[\x80-\x9f]//g'; }

# At most $1 bytes; the rest is dropped, so the writer isn't stopped.
cap() {
	head -c "$1"
	cat >/dev/null
}

# guest MINUTES STEP [URL]: run a step of guest.sh in the sandbox. The limits
# add up to less than TimeoutStartSec in programs/sbx-nightly.nix.
guest() {
	timeout "$1m" sbx --no-input exec "$name" \
		env BASH_ENV=/etc/sandbox-persistent.sh CLAUDE_CODE_OAUTH_TOKEN="$placeholder" \
		bash -c "$(cat "$guest")" guest "$2" "$branch" "${3-}" 9>&- </dev/null
}

# After a night off the job runs at login, maybe before there is a network
# or an unlocked keyring.
wait_for() {
	local _
	for _ in {1..30}; do
		if "$@" >/dev/null 2>&1; then return 0; fi
		if ((test_login)); then return 1; fi
		sleep "$wait_step"
	done
	return 1
}

create() {
	# Written first: a sandbox without a marker isn't ours to remove.
	echo incomplete >"$marker"
	if ! sbx_ create --name "$name" --kit "$kit" --cpus 6 --memory 8g "$workload" ||
		! sbx_ policy allow network --sandbox "$name" "$hosts"; then
		fail "couldn't create the sandbox"
	fi
	printf '%s\n' "$recipe" "$(date +%s)" >"$marker"
}

# The sandbox keeps its Nix store from night to night, but is replaced when
# its recipe changes and every week.
ensure_sandbox() {
	local names made_from='' created=0
	names=$(sbx_ ls -q) || fail "sbx doesn't answer; is it logged in and the keyring unlocked?"
	if grep -qxF "$name" <<<"$names"; then
		[[ -e $marker ]] || fail "a sandbox named $name exists that this job didn't create"
		{ IFS= read -r made_from && read -r created; } <"$marker" || true
		if [[ $made_from == "$recipe" ]] &&
			(($(date +%s) - created < max_age_days * 86400)); then
			started=1
			connect_claude
			return
		fi
		sbx_ rm --force "$name" || fail "couldn't remove the old sandbox"
	fi
	started=1
	create
	connect_claude
}

# Every time: the path of secret-tool changes with updates, and the old one
# is garbage-collected.
connect_claude() {
	sbx_ secret set-custom --sandbox "$name" --host api.anthropic.com \
		--placeholder "$placeholder" --command "${lookup[*]}" ||
		fail "couldn't give the sandbox its Claude token"
	# So the VM and its proxy start with the rules and the secret in place.
	sbx_ stop "$name" || fail "couldn't restart the sandbox"
}

started=0
finish() {
	local status=$?
	# Frees its memory, and ends whatever still runs in it.
	if ((started)); then sbx_ stop "$name" >/dev/null 2>&1 || true; fi
	exit "$status"
}
trap finish EXIT

lookup=("$(command -v secret-tool)" lookup service sbx-nightly)
no_token="no Claude token in the keyring, or it is locked; see 'Nightly update check' in nix-config's README"

if ((test_login)); then
	wait_for "${lookup[@]}" || fail "$no_token"
	ensure_sandbox
	guest 5 login | plain
	exit
fi

# Reports of the last month are enough.
find "$state" -maxdepth 1 -type f -name '20??-??-??.*' -mtime +30 -delete
rm -f "$bundle"
exec > >(plain 9>&- | cap "$max_log" 9>&- | tee "$log" 9>&-) 2>&1

wait_for curl -sfI --max-time 10 https://github.com || fail "no network"
wait_for "${lookup[@]}" || fail "$no_token"
ensure_sandbox

rc=0
guest 15 prepare "$repository" || rc=$?
case $rc in
0) ;;
10)
	printf '# %s: nothing to update\n' "$date" >"$report"
	exit 0
	;;
*) fail "couldn't clone the repository or update flake.lock (status $rc)" ;;
esac

rc=0
guest 90 check || rc=$?
case $rc in
0)
	printf '# %s: the update passes nix flake check\n' "$date" >"$report"
	exit 0
	;;
124 | 125) fail "the check didn't finish (status $rc)" ;;
esac

# The sandbox builds without Nix's own sandbox and reaches fewer hosts than
# this machine: only blame the update if main passes there.
rc=0
guest 45 check-main || rc=$?
case $rc in
0) ;;
124 | 125) fail "the check of main didn't finish (status $rc)" ;;
*) fail "nix flake check fails on main too, so it isn't the update; it may be the sandbox" ;;
esac

echo "== Claude"
guest 5 login || fail "the update breaks nix flake check, and Claude can't run in the sandbox; try sbx-nightly --test-login"
# Claude can change anything in there, so later nights get a new sandbox.
echo incomplete >"$marker"
summary=$(guest 60 fix | plain | cap "$max_summary") || summary+=$'\n(Claude stopped early.)'
# Ends what it may have left running.
sbx_ stop "$name" || fail "couldn't restart the sandbox after Claude's session"

outcome="the update breaks nix flake check, and Claude has no working fix"
rc=0
guest 5 settle || rc=$?
if ((rc == 0)); then
	guest 45 check || rc=$?
	case $rc in
	0) fix="Claude has a fix that passes" ;;
	124 | 125) fix="Claude has a fix, but its check didn't finish" ;;
	*) fix= ;;
	esac
	if [[ -n $fix ]]; then
		if guest 5 bundle | cap "$max_bundle" | base64 -d >"$bundle.tmp" && [[ -s $bundle.tmp ]]; then
			mv "$bundle.tmp" "$bundle"
			outcome="the update breaks nix flake check; $fix"
		else
			rm -f "$bundle.tmp"
			fail "Claude has a fix, but it couldn't be copied out of the sandbox"
		fi
	fi
elif ((rc != 10)); then
	fail "the update breaks nix flake check, and Claude's work couldn't be read (status $rc)"
fi

{
	printf '# %s: %s\n\n' "$date" "$outcome"
	if [[ -e $bundle ]]; then
		printf 'Get the fix, and read it before building it:\n\n'
		printf '    git fetch --no-recurse-submodules origin\n'
		printf '    git fetch --no-recurse-submodules %s %s:%s\n' "$bundle" "$branch" "$branch"
		printf '    git log -p origin/main..%s\n\n' "$branch"
	fi
	printf "Log: %s\n\n## Claude's summary\n\n%s\n" "$log" "$summary"
} >"$report"
notify "Nightly update check" "$outcome. See $report"
