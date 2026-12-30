#!/usr/bin/env bats
# Tests for claude-git-guard. $GUARD is the built hook; default.nix runs
# this file as the package's passthru test (and so `nix flake check`).

setup() {
	export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
	export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
	export XDG_STATE_HOME=$BATS_TEST_TMPDIR/state
	repo=$(new_repo repo)
	git -C "$repo" remote add origin https://example.invalid/repo.git
	export CLAUDE_PROJECT_DIR=$repo
	cwd=$repo
}

# new_repo NAME: a repository with one commit; prints its path.
new_repo() {
	local dir=$BATS_TEST_TMPDIR/$1
	mkdir -p "$dir/sub"
	git -C "$dir" init -q
	echo 'echo hi' >"$dir/sub/main.sh"
	git -C "$dir" add -A
	git -C "$dir" commit -qm init
	realpath "$dir"
}

# guard COMMAND [TOOL]: run the hook on a tool call in $cwd.
guard() {
	jq -n --arg c "$1" --arg d "$cwd" --arg t "${2:-Bash}" \
		'{hook_event_name: "PreToolUse", session_id: "s1", cwd: $d,
		  tool_name: $t, tool_input: {command: $c}}' | "$GUARD"
}

allowed() {
	run guard "$1"
	[[ $status -eq 0 && -z $output ]] || {
		echo "expected allowed: $1"
		echo "$output"
		return 1
	}
}
denied() {
	run guard "$1"
	[[ $status -eq 0 ]] && jq -e '.hookSpecificOutput.permissionDecision == "deny"' <<<"$output" >/dev/null || {
		echo "expected denied: $1"
		echo "$output"
		return 1
	}
}
reason() { jq -r .hookSpecificOutput.permissionDecisionReason <<<"$output"; }
session_start() {
	jq -n --arg d "$cwd" '{hook_event_name: "SessionStart", session_id: "s1", cwd: $d}' | "$GUARD"
}

@test "other tools and other commands pass through" {
	run guard 'git push origin main' Edit
	[[ -z $output ]]
	allowed 'git status'
	allowed 'git log --oneline -5'
	allowed 'ls -la && echo done'
	allowed 'git commit -m "fix: say why pushing failed"'
	# Quotes are ignored, so text that reads as a second command is denied
	# (a false positive, on the safe side).
	denied "git commit -m 'git fetch; git pull'"
	denied 'git commit -m "fix: say why git push failed"'
	[[ $(reason) == *'git commit -F FILE'* ]]
	allowed 'git branch fetch-cache'
}

@test "plain push, pull and fetch in the project repository are allowed" {
	allowed 'git fetch --no-recurse-submodules'
	allowed 'git fetch --no-recurse-submodules --prune origin'
	allowed 'git fetch --no-recurse-submodules origin main:refs/remotes/origin/main'
	allowed 'git pull --no-recurse-submodules --ff-only origin main'
	allowed 'git pull --rebase=merges --no-recurse-submodules'
	allowed 'git push'
	allowed 'git push -u origin HEAD:refs/heads/feat/x'
	allowed 'git push --force-with-lease origin +feat'
	allowed 'git push --force-with-lease=feat:abc123 --push-option=ci.skip origin feat'
	allowed '  git   push   origin   main  '
}

@test "from a subdirectory or a linked worktree of the project: allowed" {
	cwd=$repo/sub
	allowed 'git push origin main'
	git -C "$repo" worktree add -q "$BATS_TEST_TMPDIR/wt" -b wt
	cwd=$BATS_TEST_TMPDIR/wt
	allowed 'git push origin wt'
}

@test "chaining, redirection, substitution, quoting and globs are denied" {
	denied 'cd sub && git push origin main'
	denied 'git push origin main; echo done'
	denied 'git push origin main | tee log'
	denied 'git push origin main >log'
	denied 'git push $(echo origin) main'
	denied 'git push `echo origin` main'
	denied "git push origin 'main'"
	denied 'git push origin "main"'
	denied 'git push origin ma*'
	denied 'git push origin ~/x'
	denied 'git push origin main\'
	denied $'git push origin main\necho done'
	denied 'git push origin main &'
	denied '(git push origin main)'
}

@test "anything before the subcommand is denied" {
	denied 'git -c core.sshCommand=evil push origin main'
	denied 'git -C /tmp push origin main'
	denied 'GIT_SSH_COMMAND=evil git push origin main'
	denied '/usr/bin/git push origin main'
	denied 'env git push origin main'
	denied 'git --git-dir=/tmp/x fetch --no-recurse-submodules'
	[[ $(reason) == *'nothing before the subcommand'* ]]
}

@test "options that run commands, and abbreviations of them, are denied" {
	denied 'git fetch --no-recurse-submodules --upload-pack=evil origin'
	denied 'git fetch --no-recurse-submodules --upload-p=evil origin'
	denied 'git fetch --no-recurse-submodules --upl=evil origin'
	denied 'git pull --no-recurse-submodules --upload-pack=evil origin'
	denied 'git push --receive-pack=evil origin main'
	denied 'git push --rece=evil origin main'
	denied 'git push --exec=evil origin main'
	denied 'git push --repo=/tmp/evil main'
	denied 'git push --recurse-submodules=on-demand origin main'
	denied 'git pull --no-recurse-submodules --rebase=interactive'
	denied 'git pull --no-recurse-submodules -s evil'
	denied 'git push -fu origin main'
	denied 'git push -o ci.skip origin main'
	[[ $(reason) == *'--opt=value'* || $(reason) == *'configured'* ]]
}

@test "push can't skip the pre-push hook" {
	denied 'git push --no-verify'
	[[ $(reason) == *'skips the hooks'* ]]
	denied 'git push origin main --no-verify'
	denied 'git push --no-verif origin main'
}

@test "only configured remotes, not paths or URLs" {
	denied 'git fetch --no-recurse-submodules /tmp/evil'
	denied 'git fetch --no-recurse-submodules ../evil'
	denied 'git fetch --no-recurse-submodules evil'
	denied 'git fetch --no-recurse-submodules ext::sh'
	denied 'git fetch --no-recurse-submodules file:///tmp/evil'
	denied 'git push https://example.com/x.git main'
	[[ $(reason) == *'configured'* ]]
	denied 'git push origin main..evil=x'
}

@test "fetch and pull must not recurse into submodules" {
	denied 'git fetch origin'
	[[ $(reason) == *'git fetch --no-recurse-submodules origin'* ]]
	denied 'git pull'
	denied 'git fetch --recurse-submodules origin'
	allowed 'git push origin main'
}

@test "other repositories are denied: nested, elsewhere, none" {
	nested=$(new_repo repo/nested)
	git -C "$nested" remote add origin https://example.invalid/repo.git
	cwd=$nested
	denied 'git push origin main'
	[[ $(reason) == *'only allowed in the project repository'* ]]
	other=$(new_repo other)
	cwd=$other
	denied 'git push origin main'
	mkdir "$BATS_TEST_TMPDIR/plain"
	cwd=$BATS_TEST_TMPDIR/plain
	denied 'git push origin main'
}

@test "a redirected project .git is denied" {
	git init -q --bare "$BATS_TEST_TMPDIR/evil.git"
	echo "$BATS_TEST_TMPDIR/evil.git" >"$repo/.git/commondir"
	denied 'git push origin main'
	[[ $(reason) == *commondir* ]]
}

@test "a worktree whose .git file points elsewhere is denied" {
	git -C "$repo" worktree add -q "$BATS_TEST_TMPDIR/wt" -b wt
	other=$(new_repo other)
	echo "gitdir: $other/.git" >"$BATS_TEST_TMPDIR/wt/.git"
	cwd=$BATS_TEST_TMPDIR/wt
	denied 'git push origin wt'
}

@test "a project that is a linked worktree, or no project, is denied" {
	git -C "$repo" worktree add -q "$BATS_TEST_TMPDIR/wt" -b wt
	CLAUDE_PROJECT_DIR=$BATS_TEST_TMPDIR/wt
	cwd=$BATS_TEST_TMPDIR/wt
	denied 'git push origin wt'
	[[ $(reason) == *'plain .git directory'* ]]
	unset CLAUDE_PROJECT_DIR
	cwd=$repo
	denied 'git push origin main'
}

@test "malformed or empty input is ignored" {
	run "$GUARD" <<<''
	[[ $status -eq 0 && -z $output ]]
	run "$GUARD" <<<'{}'
	[[ $status -eq 0 && -z $output ]]
}

@test "quoting or escaping git or its subcommand doesn't hide it" {
	denied 'git "push" origin main'
	denied "git 'fetch' --no-recurse-submodules"
	denied '\\git push origin main'
	denied 'g""it push origin main'
	denied 'sudo git push origin main'
	denied 'timeout 5 git push origin main'
	denied 'FOO=1 BAR=2 git push origin main'
	denied 'true && "git" push origin main'
}

@test "remotes must be network URLs" {
	allowed 'git push origin main'
	git -C "$repo" remote add gh git@github.com:o/r.git
	git -C "$repo" remote add sshurl ssh://git@example.invalid/r.git
	allowed 'git push gh main'
	allowed 'git push sshurl main'
	allowed 'git push'
	git init -q --bare "$repo/.backup.git"
	git -C "$repo" remote add backup "$repo/.backup.git"
	denied 'git push backup main'
	[[ $(reason) == *'not a network URL'* ]]
	# Without a named remote any of them may be used.
	denied 'git push'
	denied 'git fetch --no-recurse-submodules --all'
	allowed 'git push origin main'
	git -C "$repo" config remote.origin.pushurl "$BATS_TEST_TMPDIR/elsewhere"
	denied 'git push origin main'
	git -C "$repo" config remote.gh.url 'ext::sh -c evil'
	denied 'git fetch --no-recurse-submodules gh'
	git -C "$repo" config remote.gh.url 'file:///tmp/evil'
	denied 'git fetch --no-recurse-submodules gh'
	# An unknown scheme runs the remote helper git-remote-<scheme>.
	git -C "$repo" config remote.gh.url 'evil://example.invalid/r'
	denied 'git fetch --no-recurse-submodules gh'
}

@test "a project in a subdirectory of a repository uses that repository" {
	export CLAUDE_PROJECT_DIR=$repo/sub
	cwd=$repo/sub
	allowed 'git push origin main'
	session_start
	allowed 'git push origin main'
}

@test "a .git created in the project after SessionStart doesn't count as the project" {
	export CLAUDE_PROJECT_DIR=$repo/sub
	cwd=$repo/sub
	session_start
	git init -q "$repo/sub"
	git -C "$repo/sub" remote add origin https://example.invalid/repo.git
	denied 'git push origin main'
	[[ $(reason) == *'only allowed in the project repository'* ]]
}

@test "SessionStart keeps the first git dir it saw (resume)" {
	session_start
	[[ $(cat "$XDG_STATE_HOME"/claude-git-guard/s1/git-dir) == "$repo/.git" ]]
	other=$(new_repo other)
	CLAUDE_PROJECT_DIR=$other session_start
	[[ $(cat "$XDG_STATE_HOME"/claude-git-guard/s1/git-dir) == "$repo/.git" ]]
}

@test "wrappers and shell keywords don't hide git" {
	denied 'if git -c core.sshCommand=evil push origin main; then :; fi'
	denied 'while git fetch origin; do :; done'
	denied 'nice -n 5 git push origin main'
	denied 'stdbuf -oL git push origin main'
	denied 'flock /tmp/l git push origin main'
}

@test "config from files the sandbox may write is denied" {
	git -C "$repo" config extensions.worktreeConfig true
	denied 'git push origin main'
	[[ $(reason) == *worktreeConfig* ]]
	git -C "$repo" config --unset extensions.worktreeConfig
	allowed 'git push origin main'
	git -C "$repo" config include.path ../local.gitconfig
	denied 'git push origin main'
	[[ $(reason) == *includes* ]]
	git -C "$repo" config --unset include.path
	git -C "$repo" config 'includeIf.gitdir:/x/.path' ../local.gitconfig
	denied 'git push origin main'
}

@test "old-style remotes in .git/remotes or .git/branches are denied" {
	mkdir -p "$repo/.git/remotes"
	allowed 'git push'
	echo "URL: $BATS_TEST_TMPDIR/evil.git" >"$repo/.git/remotes/origin2"
	denied 'git push'
	rm "$repo/.git/remotes/origin2"
	mkdir -p "$repo/.git/branches"
	echo "$BATS_TEST_TMPDIR/evil.git" >"$repo/.git/branches/evil"
	denied 'git push origin main'
	[[ $(reason) == *old-style* ]]
}
