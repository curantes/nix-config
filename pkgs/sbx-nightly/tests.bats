#!/usr/bin/env bats
# Tests for sbx-nightly. $SBX_NIGHTLY is the built program; default.nix runs
# this file as the package's passthru test (and so `nix flake check`). A fake
# sbx runs the guest steps right here, with $MOCK/vm as the sandbox's home,
# against a real local repository; fake nix and claude act on files in $MOCK.
# setup is a night where the update passes.

bats_require_minimum_version 1.5.0

setup() {
	export HOME=$BATS_TEST_TMPDIR/home MOCK=$BATS_TEST_TMPDIR/mock
	unset XDG_STATE_HOME
	export SBX_NIGHTLY_REPOSITORY=$BATS_TEST_TMPDIR/demo SBX_NIGHTLY_WAIT_STEP=0
	export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
	export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
	state=$HOME/.local/state/sbx-nightly
	today=$(date +%F)
	mkdir -p "$state" "$MOCK/bin" "$MOCK/vm"
	: >"$MOCK/calls"
	: >"$MOCK/sandboxes"

	git init -q -b main "$SBX_NIGHTLY_REPOSITORY"
	echo '"rev": "old"' >"$SBX_NIGHTLY_REPOSITORY/flake.lock"
	git -C "$SBX_NIGHTLY_REPOSITORY" add flake.lock
	git -C "$SBX_NIGHTLY_REPOSITORY" commit -qm init

	# When these tests run in a real sandbox, as part of the nightly check, its
	# BASH_ENV file exists and would put the real nix before the fake one.
	mock sbx 'shift # --no-input
		if [[ $1 != exec ]]; then echo "sbx $*" >>"$MOCK/calls"; fi
		case $1 in
		ls) [[ ! -e $MOCK/no-daemon ]] && cat "$MOCK/sandboxes" ;;
		create) echo "$3" >"$MOCK/sandboxes" ;;
		policy) [[ ! -e $MOCK/policy-fails ]] ;;
		rm) : >"$MOCK/sandboxes" ;;
		exec) shift 2
			step=${*: -3:1}
			echo "step $step" >>"$MOCK/calls"
			if [[ $step == settle ]]; then touch "$MOCK/settled"; fi
			if [[ $step == check && -e $MOCK/settled && -e $MOCK/recheck-hangs ]]; then exit 124; fi
			HOME=$MOCK/vm exec "${@/#BASH_ENV=*/BASH_ENV=}" ;;
		esac'
	# The check fails on a tree with the new lock and no fix.
	mock nix 'case "$1 $2" in
		"flake update") [[ -e $MOCK/no-update ]] || echo "\"rev\": \"new\"" >flake.lock ;;
		"flake check")
			[[ ! -e $MOCK/main-broken ]] || exit 1
			[[ ! -e $MOCK/breaks || $(cat flake.lock) == *old* || -e fix ]] ;;
		esac'
	mock claude '[[ ! -e $MOCK/login-fails ]] || exit 1
		if [[ $* == *"word ok"* ]]; then echo ok; exit; fi
		echo "claude token=$CLAUDE_CODE_OAUTH_TOKEN" >>"$MOCK/calls"
		. "$MOCK/claude-does"
		printf "Fixed\033[31m it.\n"'
	echo 'touch fix; git add fix; git commit -qm "fix: it"' >"$MOCK/claude-does"
	mock curl '[[ ! -e $MOCK/offline ]]'
	mock notify-send 'echo "notify $*" >>"$MOCK/calls"'
	mock secret-tool '[[ ! -e $MOCK/no-token ]] && echo sk-real-token'
	export PATH=$MOCK/bin:$PATH
}

mock() {
	printf '#!%s\n%s\n' "$BASH" "$2" >"$MOCK/bin/$1"
	chmod +x "$MOCK/bin/$1"
}

called() { grep -q -- "$1" "$MOCK/calls"; }
# Not `! called`: bats ignores a negated command that fails.
not_called() { if called "$1"; then return 1; fi; }
reported() { grep -q -- "$1" "$state/$today.md"; }

@test "a passing update is reported without Claude or a notification" {
	run -0 "$SBX_NIGHTLY"
	reported "passes nix flake check"
	not_called '^claude'
	not_called '^notify'
	[ ! -e "$state/$today.bundle" ]
}

@test "nothing to update ends before the check" {
	touch "$MOCK/no-update"
	run -0 "$SBX_NIGHTLY"
	reported "nothing to update"
	not_called '^step check'
}

@test "a fix comes out as a bundle the repository can fetch" {
	touch "$MOCK/breaks"
	run -0 "$SBX_NIGHTLY"
	reported "has a fix that passes"
	called '^notify'
	git -C "$SBX_NIGHTLY_REPOSITORY" fetch -q "$state/$today.bundle" "nightly/$today:nightly/$today"
	[ "$(git -C "$SBX_NIGHTLY_REPOSITORY" rev-list --count "main..nightly/$today")" = 2 ]
}

@test "terminal escapes from the sandbox don't reach the report" {
	touch "$MOCK/breaks"
	run -0 "$SBX_NIGHTLY"
	reported 'Fixed\[31m it'
	run -1 grep -q $'\033' "$state/$today.md"
}

@test "an uncommitted fix doesn't count" {
	touch "$MOCK/breaks"
	echo 'touch fix' >"$MOCK/claude-does"
	run -0 "$SBX_NIGHTLY"
	reported "no working fix"
	[ ! -e "$state/$today.bundle" ]
}

@test "a committed fix that doesn't pass isn't handed over" {
	touch "$MOCK/breaks"
	echo 'touch other; git add other; git commit -qm other' >"$MOCK/claude-does"
	run -0 "$SBX_NIGHTLY"
	reported "no working fix"
	[ ! -e "$state/$today.bundle" ]
}

@test "dropping the update isn't a fix" {
	touch "$MOCK/breaks"
	echo 'git reset -q --hard origin/main; touch x; git add x; git commit -qm x' >"$MOCK/claude-does"
	run -0 "$SBX_NIGHTLY"
	reported "no working fix"
	[ ! -e "$state/$today.bundle" ]
}

@test "bringing back the old revision isn't a fix" {
	touch "$MOCK/breaks"
	echo 'git revert --no-edit HEAD >/dev/null' >"$MOCK/claude-does"
	run -0 "$SBX_NIGHTLY"
	reported "no working fix"
	[ ! -e "$state/$today.bundle" ]
}

@test "a fix is found when Claude ends on another commit" {
	touch "$MOCK/breaks"
	echo 'git checkout -q --detach origin/main' >>"$MOCK/claude-does"
	run -0 "$SBX_NIGHTLY"
	reported "has a fix that passes"
}

@test "a fix whose check doesn't finish is handed over as such" {
	touch "$MOCK/breaks" "$MOCK/recheck-hangs"
	run -0 "$SBX_NIGHTLY"
	reported "check didn't finish"
	[ -s "$state/$today.bundle" ]
}

@test "a Claude that can't run is a failed job" {
	touch "$MOCK/breaks" "$MOCK/login-fails"
	run -1 "$SBX_NIGHTLY"
	reported "Claude can't run"
	called '^notify'
}

@test "the sandbox is replaced after Claude worked in it" {
	touch "$MOCK/breaks"
	run -0 "$SBX_NIGHTLY"
	not_called '^sbx rm'
	run -0 "$SBX_NIGHTLY"
	called '^sbx rm --force nightly-demo$'
}

@test "Claude isn't asked when main fails too" {
	touch "$MOCK/main-broken"
	run -1 "$SBX_NIGHTLY"
	reported "fails on main too"
	called '^notify'
	not_called '^claude'
}

@test "the sandbox only ever sees a placeholder for the token" {
	touch "$MOCK/breaks"
	run -0 "$SBX_NIGHTLY"
	called '^sbx secret set-custom --sandbox nightly-demo --host api.anthropic.com --placeholder sk-ant-oat01-sbx-nightly-placeholder --command .*secret-tool lookup'
	called '^claude token=sk-ant-oat01-sbx-nightly-placeholder$'
	run -1 grep -r sk-real-token "$MOCK/calls" "$state"
}

@test "the sandbox gets no path from this machine" {
	run -0 "$SBX_NIGHTLY"
	called '^sbx create --name nightly-demo --kit '
	not_called "^sbx create .*$BATS_TEST_TMPDIR"
	not_called '^sbx create .*--clone'
}

@test "the sandbox is kept the next night and stopped after each" {
	run -0 "$SBX_NIGHTLY"
	: >"$MOCK/calls"
	run -0 "$SBX_NIGHTLY"
	not_called '^sbx create'
	not_called '^sbx rm'
	called '^sbx secret set-custom'
	[ "$(tail -n 1 "$MOCK/calls")" = "sbx stop nightly-demo" ]
}

@test "a week-old sandbox is replaced" {
	run -0 "$SBX_NIGHTLY"
	sed -i "2s/.*/$(($(date +%s) - 8 * 86400))/" "$state/sandbox"
	run -0 "$SBX_NIGHTLY"
	called '^sbx rm --force nightly-demo$'
	[ "$(grep -c '^sbx create' "$MOCK/calls")" = 2 ]
}

@test "a sandbox made from other kits or hosts is replaced" {
	run -0 "$SBX_NIGHTLY"
	sed -i "1s/.*/old-workload old-kit/" "$state/sandbox"
	run -0 "$SBX_NIGHTLY"
	called '^sbx rm --force nightly-demo$'
}

@test "a sandbox whose setup failed is replaced the next night" {
	touch "$MOCK/policy-fails"
	run -1 "$SBX_NIGHTLY"
	not_called '^step'
	rm "$MOCK/policy-fails"
	run -0 "$SBX_NIGHTLY"
	called '^sbx rm --force nightly-demo$'
}

@test "a sandbox of that name made by someone else is left alone" {
	echo nightly-demo >"$MOCK/sandboxes"
	run -1 "$SBX_NIGHTLY"
	not_called '^sbx rm'
	not_called '^sbx stop'
	reported "didn't create"
}

@test "no token, no network or no sbx fails with a notification" {
	for problem in no-token offline no-daemon; do
		: >"$MOCK/calls"
		touch "$MOCK/$problem"
		run -1 "$SBX_NIGHTLY"
		called '^notify'
		not_called '^sbx create'
		rm "$MOCK/$problem"
	done
}

@test "--test-login only asks Claude" {
	run -0 "$SBX_NIGHTLY" --test-login
	[ "${lines[-1]}" = ok ]
	called '^step login'
	not_called '^step prepare'
	[ ! -e "$state/$today.md" ]
}

@test "a second run doesn't start while one is running" {
	exec 8>"$state/lock"
	flock -n 8
	run -1 "$SBX_NIGHTLY"
	[[ $output == *"already running"* ]]
	not_called '^sbx'
}
