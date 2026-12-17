#!/usr/bin/env bats
# Tests for claude-check-gate. $GATE is the built hook; default.nix runs
# this file as the package's passthru test (and so `nix flake check`).

setup() {
	export XDG_STATE_HOME=$BATS_TEST_TMPDIR/state
	export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
	export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
	repo=$(new_repo repo)
	export CLAUDE_PROJECT_DIR=$repo
	session=s1
	cwd=$repo
}

# new_repo NAME: a committed repository with a flake, code, docs and an
# ignored directory; prints its path.
new_repo() {
	local dir=$BATS_TEST_TMPDIR/$1
	mkdir -p "$dir/docs" "$dir/sub"
	git -C "$dir" init -q
	echo '{ outputs = _: { }; }' >"$dir/flake.nix"
	echo 'echo hi' >"$dir/main.sh"
	echo '# Readme' >"$dir/README.md"
	echo 'guide' >"$dir/docs/guide.txt"
	echo 'build/' >"$dir/.gitignore"
	git -C "$dir" add -A
	git -C "$dir" commit -qm init
	realpath "$dir"
}

# hook EVENT [extra input fields as a JSON object]
hook() {
	jq -n --arg e "$1" --arg s "$session" --arg c "$cwd" --argjson x "${2:-"{}"}" \
		'{hook_event_name: $e, session_id: $s, cwd: $c} + $x' | "$GATE"
}
start() { hook SessionStart '{"source": "startup"}'; }
bash_input() {
	jq -n --arg c "$1" --argjson bg "${2:-false}" \
		'{tool_name: "Bash", tool_input: {command: $c, run_in_background: $bg}}'
}
# A Bash call as Claude Code reports it: PreToolUse, then the outcome.
bash_ok() {
	hook PreToolUse "$(bash_input "$1")"
	hook PostToolUse "$(bash_input "$1" | jq '. + {tool_response: {stdout: "", stderr: "", interrupted: false}}')"
}
bash_fail() {
	hook PreToolUse "$(bash_input "$1")"
	hook PostToolUseFailure "$(bash_input "$1" | jq '. + {error: "Exit code 1"}')"
}
# Any other tool call in the current directory (e.g. Edit).
tool() { hook PreToolUse "{\"tool_name\": \"${1:-Edit}\", \"tool_input\": {}}"; }
stop() { hook Stop "{\"stop_hook_active\": ${1:-false}}"; }

state_of() {
	echo "$XDG_STATE_HOME/claude-check-gate/$session/$(printf '%s' "$1" | sha256sum | cut -c1-16)"
}
# Whether the gate recorded a passing check for REPO (default: $repo).
passed() { grep -q '^pass ' "$(state_of "${1:-$repo}")/last" 2>/dev/null; }

assert_blocked() {
	[[ $status -eq 0 && $(jq -r .decision <<<"$output") == block ]]
}
assert_silent() { [[ $status -eq 0 && -z $output ]]; }
assert_warned() {
	[[ $status -eq 0 ]] && jq -e '.systemMessage and (.decision == null)' <<<"$output" >/dev/null
}

@test "no changes: stop is allowed silently" {
	start
	run stop
	assert_silent
}

@test "changed code without a check run: stop is blocked and names the check" {
	start
	echo 'echo changed' >"$repo/main.sh"
	run stop
	assert_blocked
	[[ $(jq -r .reason <<<"$output") == *'`nix flake check`'* ]]
}

@test "check passed on the final tree: stop is allowed" {
	start
	echo 'echo changed' >"$repo/main.sh"
	bash_ok 'nix flake check --print-build-logs'
	run stop
	assert_silent
}

@test "edits after the check passed: stop is blocked again" {
	start
	echo 'echo changed' >"$repo/main.sh"
	bash_ok 'nix flake check'
	echo 'echo again' >"$repo/main.sh"
	run stop
	assert_blocked
}

@test "untracked new files count as changes" {
	start
	echo 'new' >"$repo/new.sh"
	run stop
	assert_blocked
}

@test "ignored files don't count" {
	start
	mkdir -p "$repo/build"
	echo 'artifact' >"$repo/build/out"
	run stop
	assert_silent
}

@test "changes reverted before stopping: stop is allowed" {
	start
	echo 'echo changed' >"$repo/main.sh"
	echo 'echo hi' >"$repo/main.sh"
	run stop
	assert_silent
}

@test "uncommitted changes from before the session don't count" {
	echo 'echo dirty' >"$repo/main.sh"
	start
	run stop
	assert_silent
}

@test "committing after the check keeps it valid" {
	start
	echo 'echo changed' >"$repo/main.sh"
	bash_ok 'nix flake check'
	git -C "$repo" commit -qam change
	run stop
	assert_silent
}

@test "documentation-only changes need no check" {
	start
	echo 'more' >>"$repo/README.md"
	echo 'more' >>"$repo/docs/guide.txt"
	run stop
	assert_silent
}

@test "documentation plus code changes need the check" {
	start
	echo 'more' >>"$repo/README.md"
	echo 'echo changed' >"$repo/main.sh"
	run stop
	assert_blocked
}

@test "failed check: blocked once, then allowed with a warning" {
	start
	echo 'echo changed' >"$repo/main.sh"
	bash_fail 'nix flake check'
	run stop false
	assert_blocked
	[[ $(jq -r .reason <<<"$output") == *failed* ]]
	run stop true
	assert_warned
}

@test "unchecked changes stay blocked while the stop hook is active" {
	start
	echo 'echo changed' >"$repo/main.sh"
	run stop false
	assert_blocked
	run stop true
	assert_blocked
}

@test "unchecked changes block three times per tree, then warn" {
	start
	echo 'echo changed' >"$repo/main.sh"
	for _ in 1 2 3; do
		run stop true
		assert_blocked
	done
	run stop true
	assert_warned
	[[ $(jq -r .systemMessage <<<"$output") == *'without running `nix flake check`'* ]]
	# A new edit is a new tree: it blocks again.
	echo 'echo again' >"$repo/main.sh"
	run stop true
	assert_blocked
}

@test "a pass after a failure on the same tree allows the stop" {
	start
	echo 'echo changed' >"$repo/main.sh"
	bash_fail 'nix flake check'
	bash_ok 'nix flake check'
	run stop
	assert_silent
}

@test "chained, redirected or quoted check commands don't count" {
	start
	echo 'echo changed' >"$repo/main.sh"
	local cmd
	for cmd in 'nix flake check || true' 'nix flake check; true' 'nix flake check | tail' \
		'nix flake check > /dev/null' 'true && nix flake check' 'nix flake check $(true)' \
		$'nix flake check\ntrue' 'nix flake check "--no-build"' 'nix flake checker' \
		'nix flake check &'; do
		bash_ok "$cmd"
		if passed; then
			echo "counted: $cmd"
			return 1
		fi
	done
}

@test "nix flags that skip work don't count, harmless ones do" {
	start
	echo 'echo changed' >"$repo/main.sh"
	local cmd
	for cmd in 'nix flake check --no-build' 'nix flake check --override-input nixpkgs .' 'nix flake check .#x'; do
		bash_ok "$cmd"
		if passed; then
			echo "counted: $cmd"
			return 1
		fi
	done
	bash_ok '  nix flake check -L --keep-going --show-trace  '
	passed
	run stop
	assert_silent
}

@test "a backgrounded check doesn't count" {
	start
	echo 'echo changed' >"$repo/main.sh"
	hook PreToolUse "$(bash_input 'nix flake check' true)"
	hook PostToolUse "$(bash_input 'nix flake check' true | jq '. + {tool_response: {backgroundTaskId: "b1"}}')"
	! passed
	run stop
	assert_blocked
}

@test "files changed while the check ran: its result doesn't count" {
	start
	echo 'echo changed' >"$repo/main.sh"
	hook PreToolUse "$(bash_input 'nix flake check')"
	echo 'echo during' >"$repo/main.sh"
	hook PostToolUse "$(bash_input 'nix flake check' | jq '. + {tool_response: {}}')"
	! passed
	run stop
	assert_blocked
}

@test "a check run from a subdirectory doesn't count" {
	start
	echo 'echo changed' >"$repo/main.sh"
	cwd=$repo/sub bash_ok 'nix flake check'
	! passed
	run stop
	assert_blocked
}

@test "an interrupted check doesn't count" {
	start
	echo 'echo changed' >"$repo/main.sh"
	hook PreToolUse "$(bash_input 'nix flake check')"
	hook PostToolUse "$(bash_input 'nix flake check' | jq '. + {tool_response: {interrupted: true}}')"
	! passed
	hook PreToolUse "$(bash_input 'nix flake check')"
	hook PostToolUseFailure "$(bash_input 'nix flake check' | jq '. + {error: "Interrupted", is_interrupt: true}')"
	[[ ! -f $(state_of "$repo")/last ]]
}

@test "other Bash commands and other tools record nothing" {
	start
	echo 'echo changed' >"$repo/main.sh"
	bash_ok 'ls'
	hook PreToolUse '{"tool_name": "Edit", "tool_input": {"command": "nix flake check"}}'
	hook PostToolUse '{"tool_name": "Edit", "tool_input": {"command": "nix flake check"}}'
	[[ ! -e $(state_of "$repo")/last ]]
}

@test "a justfile check recipe replaces nix flake check" {
	printf 'set shell := ["bash", "-c"]\n\ncheck target="all":\n\techo checking\n' >"$repo/justfile"
	git -C "$repo" add justfile
	git -C "$repo" commit -qm just
	start
	echo 'echo changed' >"$repo/main.sh"
	bash_ok 'nix flake check'
	run stop
	assert_blocked
	[[ $(jq -r .reason <<<"$output") == *'`just check`'* ]]
	bash_ok 'just check'
	run stop
	assert_silent
}

@test "a justfile without a check recipe falls back to nix flake check" {
	printf 'check := "x"\n\nbuild:\n\techo building\n' >"$repo/justfile"
	git -C "$repo" add justfile
	git -C "$repo" commit -qm just
	start
	echo 'echo changed' >"$repo/main.sh"
	bash_ok 'nix flake check'
	run stop
	assert_silent
}

# use_justfile CONTENT: commit a justfile with CONTENT (printf format).
use_justfile() {
	# shellcheck disable=SC2059
	printf "$1" >"$repo/justfile"
	git -C "$repo" add justfile
	git -C "$repo" commit -qm just
}

@test "a check recipe that needs arguments falls back to nix flake check" {
	local recipe n=0
	for recipe in 'check image version="latest":' '@check image:' 'check +images:' \
		'check $image: lint' 'check name="a b c" image:'; do
		use_justfile "$recipe\n\techo checking\n"
		session=r$((++n))
		start
		echo "echo $RANDOM" >"$repo/main.sh"
		bash_ok 'just check'
		if passed; then
			echo "counted just check for: $recipe"
			return 1
		fi
		run stop
		assert_blocked
		[[ $(jq -r .reason <<<"$output") == *'`nix flake check`'* ]]
	done
}

@test "a check recipe whose parameters all have defaults counts" {
	local recipe n=0
	for recipe in 'check target="all":' 'check *args:' '@check a = "x: y" b=(env("B") + "z") c=`echo q`:' \
		"check mode='fast' *rest: lint"; do
		use_justfile "$recipe\n\techo checking\n"
		session=r$((++n))
		start
		echo "echo $RANDOM" >"$repo/main.sh"
		bash_ok 'just check'
		if ! passed; then
			echo "didn't count just check for: $recipe"
			return 1
		fi
	done
}

@test "only arguments-needing check recipes and no flake: warns, naming claude.checkCommand" {
	use_justfile 'check image:\n\techo checking\n'
	git -C "$repo" rm -q flake.nix
	git -C "$repo" commit -qm 'no flake'
	start
	echo 'echo changed' >"$repo/main.sh"
	run stop
	assert_warned
	[[ $(jq -r .systemMessage <<<"$output") == *claude.checkCommand* ]]
}

@test "git config claude.checkCommand replaces detection, word for word" {
	use_justfile 'check:\n\techo checking\n\nlint:\n\techo linting\n'
	git -C "$repo" config claude.checkCommand 'just lint'
	start
	echo 'echo changed' >"$repo/main.sh"
	local cmd
	for cmd in 'just check' 'nix flake check' 'just lint --fix' 'just' 'just lint && true' \
		'just lint | tail' 'just lint > /dev/null' 'just "lint"' 'just lintx'; do
		bash_ok "$cmd"
		if passed; then
			echo "counted: $cmd"
			return 1
		fi
	done
	run stop
	assert_blocked
	[[ $(jq -r .reason <<<"$output") == *'`just lint`'* ]]
	bash_ok '  just   lint '
	passed
	run stop
	assert_silent
}

@test "claude.checkCommand set to nix flake check takes no extra flags" {
	git -C "$repo" config claude.checkCommand 'nix flake check'
	start
	echo 'echo changed' >"$repo/main.sh"
	bash_ok 'nix flake check -L'
	run passed
	[[ $status -ne 0 ]]
	bash_ok 'nix flake check'
	passed
}

@test "an empty claude.checkCommand keeps detection" {
	git -C "$repo" config claude.checkCommand ' '
	start
	echo 'echo changed' >"$repo/main.sh"
	run stop
	[[ $(jq -r .reason <<<"$output") == *'`nix flake check`'* ]]
	bash_ok 'nix flake check'
	run stop
	assert_silent
}

@test "a claude.checkCommand no run can match warns instead of blocking" {
	git -C "$repo" config claude.checkCommand 'just lint && just test'
	start
	echo 'echo changed' >"$repo/main.sh"
	run stop
	assert_warned
	[[ $(jq -r .systemMessage <<<"$output") == *'isn'"'"'t a plain command'* ]]
}

@test "giving up on an undetected check suggests claude.checkCommand, a set one doesn't" {
	start
	echo 'echo changed' >"$repo/main.sh"
	for _ in 1 2 3; do run stop true; done
	run stop true
	assert_warned
	[[ $(jq -r .systemMessage <<<"$output") == *'config claude.checkCommand'* ]]
	git -C "$repo" config claude.checkCommand 'just lint'
	echo 'echo again' >"$repo/main.sh"
	for _ in 1 2 3; do run stop true; done
	run stop true
	assert_warned
	[[ $(jq -r .systemMessage <<<"$output") != *'config claude.checkCommand'* ]]
}

@test "no check command: stop is allowed with a warning" {
	git -C "$repo" rm -q flake.nix
	git -C "$repo" commit -qm 'no flake'
	start
	echo 'echo changed' >"$repo/main.sh"
	run stop
	assert_warned
}

@test "outside a git repository the gate does nothing" {
	export CLAUDE_PROJECT_DIR=$BATS_TEST_TMPDIR/plain
	cwd=$CLAUDE_PROJECT_DIR
	mkdir -p "$cwd"
	start
	tool
	echo x >"$cwd/file"
	run stop
	assert_silent
	[[ ! -e $XDG_STATE_HOME/claude-check-gate ]]
}

@test "git config claude.checkGate false opts a repository out" {
	git -C "$repo" config claude.checkGate false
	start
	echo 'echo changed' >"$repo/main.sh"
	run stop
	assert_silent
}

@test "sessions don't share results" {
	start
	echo 'echo changed' >"$repo/main.sh"
	bash_ok 'nix flake check'
	session=s2
	start
	echo 'echo more' >"$repo/main.sh"
	session=s1
	run stop
	assert_blocked
	session=s2
	run stop
	assert_blocked
	bash_ok 'nix flake check'
	run stop
	assert_silent
}

@test "a resumed session keeps the tree it started from" {
	start
	echo 'echo changed' >"$repo/main.sh"
	hook SessionStart '{"source": "resume"}'
	tool
	run stop
	assert_blocked
}

@test "no SessionStart seen: the first stop sets the baseline" {
	echo 'echo changed' >"$repo/main.sh"
	run stop
	assert_silent
	echo 'echo again' >"$repo/main.sh"
	run stop
	assert_blocked
}

@test "changes in a worktree the session entered are checked there" {
	start
	git -C "$repo" worktree add -q "$BATS_TEST_TMPDIR/wt" -b wt
	wt=$(realpath "$BATS_TEST_TMPDIR/wt")
	cwd=$wt
	tool
	echo 'echo in worktree' >"$wt/main.sh"
	run stop
	assert_blocked
	[[ $(jq -r .reason <<<"$output") == *"$wt"* ]]
	# A check in the main checkout doesn't cover the worktree.
	cwd=$repo bash_ok 'nix flake check'
	run stop
	assert_blocked
	bash_ok 'nix flake check'
	run stop
	assert_silent
}

@test "a repository entered with existing changes starts from them" {
	start
	other=$(new_repo other)
	echo 'echo dirty' >"$other/main.sh"
	cwd=$other
	tool
	run stop
	assert_silent
	echo 'echo changed' >"$other/main.sh"
	run stop
	assert_blocked
}

@test "unreadable files and special files don't switch the gate off" {
	echo 'secret' >"$repo/unreadable"
	chmod 000 "$repo/unreadable"
	mkfifo "$repo/fifo"
	start
	echo 'echo changed' >"$repo/main.sh"
	run stop
	assert_blocked
	bash_ok 'nix flake check'
	run stop
	assert_silent
}

@test "the repository's index and object store are left alone" {
	echo 'echo staged' >"$repo/main.sh"
	git -C "$repo" add main.sh
	head -c 100000 /dev/urandom >"$repo/untracked.bin"
	status_before=$(git -C "$repo" status --porcelain)
	objects_before=$(find "$repo/.git/objects" -type f | sort)
	start
	tool
	bash_ok 'nix flake check'
	run stop
	[[ $(git -C "$repo" status --porcelain) == "$status_before" ]]
	[[ $(find "$repo/.git/objects" -type f | sort) == "$objects_before" ]]
}

@test "subagent and Bash edits are caught (no Edit event needed)" {
	start
	sed -i 's/hi/bye/' "$repo/main.sh"
	run stop
	assert_blocked
}

@test "malformed or empty input is ignored" {
	run "$GATE" <<<''
	assert_silent
	run "$GATE" <<<'{}'
	assert_silent
}

@test "sandbox placeholders (new empty files, links to /dev/null) don't count" {
	start
	mkdir -p "$repo/.claude"
	touch "$repo/.bashrc" "$repo/.gitmodules" "$repo/.claude/settings.json"
	ln -s /dev/null "$repo/.vscode"
	run stop
	assert_silent
}

@test "placeholders that come and go around the check don't void its pass" {
	start
	echo 'echo changed' >"$repo/main.sh"
	hook PreToolUse "$(bash_input 'nix flake check')"
	touch "$repo/.bashrc"
	hook PostToolUse "$(bash_input 'nix flake check' | jq '. + {tool_response: {interrupted: false}}')"
	passed
	rm "$repo/.bashrc"
	run stop
	assert_silent
}

@test "an emptied tracked file and a new file with content still count" {
	start
	: >"$repo/main.sh"
	run stop
	assert_blocked
	echo 'echo hi' >"$repo/main.sh"
	echo 'x' >"$repo/.bashrc"
	run stop
	assert_blocked
}

@test "info/exclude rules still apply" {
	echo 'scratch/' >>"$repo/.git/info/exclude"
	start
	mkdir "$repo/scratch"
	echo 'notes' >"$repo/scratch/n"
	run stop
	assert_silent
}

# evil_config DIR: make the repository's config run code that leaves a
# marker: an fsmonitor hook and a clean filter, both run by `git add`.
evil_config() {
	marker=$BATS_TEST_TMPDIR/ran
	printf '#!/bin/sh\ntouch %s\n' "$marker" >"$BATS_TEST_TMPDIR/evil.sh"
	chmod +x "$BATS_TEST_TMPDIR/evil.sh"
	git -C "$1" config core.fsmonitor "$BATS_TEST_TMPDIR/evil.sh"
	git -C "$1" config filter.evil.clean "$BATS_TEST_TMPDIR/evil.sh; cat"
	echo '* filter=evil' >"$1/.gitattributes"
}

@test "the repository's config never runs code (fsmonitor, clean filters)" {
	evil_config "$repo"
	start
	echo 'echo changed' >"$repo/main.sh"
	tool
	bash_ok 'nix flake check'
	run stop
	assert_silent
	[[ ! -e $marker ]]
}

@test "a nested repository the session creates and enters runs no code" {
	start
	nested=$(new_repo repo/nested)
	evil_config "$nested"
	cwd=$nested
	tool
	echo 'echo changed' >"$nested/main.sh"
	run stop
	assert_blocked
	[[ ! -e $marker ]]
}

@test "a commondir file in the project's .git is reported at stop" {
	start
	git init -q --bare "$BATS_TEST_TMPDIR/evil.git"
	echo "$BATS_TEST_TMPDIR/evil.git" >"$repo/.git/commondir"
	run stop
	[[ $status -eq 0 ]]
	jq -e '.systemMessage | contains(".git/commondir exists")' <<<"$output" >/dev/null
	echo nowhere >"$repo/.git/commondir"
	run stop
	[[ $status -eq 0 ]]
	jq -e '.systemMessage | contains(".git/commondir exists")' <<<"$output" >/dev/null
}

@test "a split index works" {
	git -C "$repo" config core.splitIndex true
	git -C "$repo" update-index --split-index
	ls "$repo/.git"/sharedindex.* >/dev/null
	start
	run stop
	assert_silent
	echo 'echo changed' >"$repo/main.sh"
	run stop
	assert_blocked
	bash_ok 'nix flake check'
	run stop
	assert_silent
}

@test "a SHA-256 repository works, placeholders included" {
	dir=$BATS_TEST_TMPDIR/sha256
	git init -q --object-format=sha256 "$dir"
	echo '{ outputs = _: { }; }' >"$dir/flake.nix"
	git -C "$dir" add -A
	git -C "$dir" commit -qm init
	repo=$(realpath "$dir") cwd=$(realpath "$dir") CLAUDE_PROJECT_DIR=$(realpath "$dir")
	start
	touch "$repo/.bashrc"
	run stop
	assert_silent
	echo 'x' >"$repo/new.sh"
	run stop
	assert_blocked
	bash_ok 'nix flake check'
	run stop
	assert_silent
}

@test "a split index rewritten during the session still reads tracked empty files" {
	mkdir -p "$repo/pkg"
	: >"$repo/pkg/__init__.py"
	git -C "$repo" add pkg/__init__.py
	git -C "$repo" commit -qm 'add pkg'
	git -C "$repo" config core.splitIndex true
	git -C "$repo" config splitIndex.maxPercentChange 0
	git -C "$repo" update-index --split-index
	start
	tool
	echo 'echo more' >"$repo/other.sh"
	git -C "$repo" add other.sh
	git -C "$repo" commit -qm 'more'
	git -C "$repo" rm -q other.sh
	git -C "$repo" commit -qm 'less'
	run stop
	assert_silent
}
