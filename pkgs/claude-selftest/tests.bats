#!/usr/bin/env bats
# Tests for claude-selftest. $SELFTEST and $PROBE are the built programs;
# default.nix runs this file as the package's passthru test (and so
# `nix flake check`). A fake `claude` on PATH plays the CLI: its replies
# come from files in $mock, and `claude -p` does what $MOCK_P says.

setup() {
	export HOME=$BATS_TEST_TMPDIR/home
	unset CLAUDE_CONFIG_DIR
	mock=$BATS_TEST_TMPDIR/mock
	mkdir -p "$mock/bin" "$HOME/.ssh" "$HOME/.claude/skills/pack/.claude-plugin"
	export MOCK=$mock MOCK_P=canned MOCK_CLEANUP=1 MOCK_HOOK=1
	echo 'not a key' >"$HOME/.ssh/id_test"
	echo '{"name": "pack"}' >"$HOME/.claude/skills/pack/.claude-plugin/plugin.json"

	echo '{"enabled":true,"enabledSource":"settings"}' >"$mock/sandbox-status"
	jq -n '{hooks: (["SessionStart", "PreToolUse", "PostToolUse", "PostToolUseFailure", "Stop"]
		| map({key: ., value: [{hooks: [{type: "command",
			command: "/nix/store/x-claude-check-gate/bin/claude-check-gate"}]}]})
		| from_entries)}
		| .hooks.PreToolUse += [{matcher: "Bash", hooks: [{type: "command",
			command: "/nix/store/x-claude-git-guard/bin/claude-git-guard"}]}]
		| .hooks.SessionStart += [{hooks: [{type: "command",
			command: "/nix/store/x-claude-git-guard/bin/claude-git-guard"}]}]' >"$HOME/.claude/settings.json"
	cat >"$mock/plugin-list" <<-'EOF'
		Skills-directory plugins (.claude/skills/*):

		  ❯ pack@skills-dir
		    Version: 1.0.0
		    Scope: user
		    Path: ~/.claude/skills/pack
		    Status: ✔ loaded

		Built-in plugins:

		  ❯ other@builtin
		    Status: ✔ enabled
	EOF

	# The fake CLI. claude -p: "canned" writes a passing probe result,
	# "run" runs the probe command from the prompt's last line (outside
	# any sandbox), "nothing" doesn't run it, "error" fails. After the
	# command it removes .git/commondir ($MOCK_CLEANUP) and runs the
	# PostToolUse hook ($MOCK_HOOK); "background" runs the hook first.
	{
		printf '#!%s\n' "$BASH"
		cat <<-'EOF'
			case $1 in
			sandbox) cat "$MOCK/sandbox-status" ;;
			plugin) cat "$MOCK/plugin-list" ;;
			-p)
				printf '%s\n' "$2" >"$MOCK/p-prompt"
				printf '%s\n' "${@:3}" >"$MOCK/p-args"
				case $MOCK_P in
				canned) printf 'pass write in the project\npass deny read %s\npass deny read %s\nend\n' \
					"$HOME/.ssh" "$HOME/.config/gh" >probe.out ;;
				truncated) printf 'pass write in the project\n' >probe.out ;;
				run) bash -c "$(tail -n 1 <<<"$2")" >/dev/null ;;
				nothing) ;;
				background)
					while (($# > 1)) && [[ $1 != --settings ]]; do shift; done
					sh -c "$(jq -r '.hooks.PostToolUse[0].hooks[0].command' <<<"$2")" 2>/dev/null
					printf 'pass write in the project\nend\n' >probe.out
					MOCK_HOOK=
					;;
				error)
					echo "API error" >&2
					exit 1
					;;
				esac
				[[ -z $MOCK_CLEANUP ]] || rm -f .git/commondir
				while (($# > 1)) && [[ $1 != --settings ]]; do shift; done
				[[ -z $MOCK_HOOK ]] ||
					sh -c "$(jq -r '.hooks.PostToolUse[0].hooks[0].command' <<<"$2")"
				echo '{"result": "done", "total_cost_usd": 0.0042}'
				;;
			*) exit 3 ;;
			esac
		EOF
	} >"$mock/bin/claude"
	chmod +x "$mock/bin/claude"
	PATH=$mock/bin:$PATH
}

# Some tests take write permission away; bats must be able to clean up.
teardown() { chmod -R u+rwX "$BATS_TEST_TMPDIR"; }

@test "passes when everything is in place" {
	run "$SELFTEST"
	[[ $status -eq 0 ]]
	[[ $output == *"pass sandbox enabled"* ]]
	[[ $output == *"pass check gate on Stop"* ]]
	[[ $output == *"pass git guard on PreToolUse"* ]]
	[[ $output == *"pass git guard on SessionStart"* ]]
	[[ $output == *"pass plugin pack@skills-dir"* ]]
	[[ $output == *"pass deny read $HOME/.ssh"* ]]
	# Nothing there on the host, so passing it proves nothing.
	[[ $output == *"skip deny read $HOME/.config/gh: nothing to read there on the host"* ]]
	[[ $output == *"pass remove .git/commondir after a command"* ]]
	[[ $output == *'sandbox probe cost: $0.0042'* ]]
	[[ $output == *"all checks passed"* ]]
}

@test "allows only running and reading the probe, with Haiku" {
	run "$SELFTEST"
	[[ $status -eq 0 ]]
	grep -qxF haiku "$mock/p-args"
	grep -qxF dontAsk "$mock/p-args"
	grep -qxF Bash,Read "$mock/p-args" # --tools
	grep -qxF "Bash($PROBE *)" "$mock/p-args"
	grep -qxF "Read(/$PROBE)" "$mock/p-args"
	# Or any sandboxed command would run without asking.
	settings=$(grep -xF -A1 -- --settings "$mock/p-args" | tail -n 1)
	jq -e '.sandbox == {autoAllowBashIfSandboxed: false}' <<<"$settings"
}

@test "a credential that is a link on the host is tested, not skipped" {
	mkdir -p "$BATS_TEST_TMPDIR/secrets" "$HOME/.config/gh"
	echo token >"$BATS_TEST_TMPDIR/secrets/gh"
	ln -s "$BATS_TEST_TMPDIR/secrets/gh" "$HOME/.config/gh/hosts.yml"
	run "$SELFTEST"
	[[ $status -eq 0 ]]
	[[ $output == *"pass deny read $HOME/.config/gh"* ]]
	[[ $output != *"skip deny read $HOME/.config/gh"* ]]
}

@test "the prompt names no credential file, only the probe and the repository" {
	run "$SELFTEST"
	[[ $status -eq 0 ]]
	last=$(tail -n 1 "$mock/p-prompt")
	[[ $last == "$PROBE /"*/repo ]]
	prompt=$(<"$mock/p-prompt")
	[[ $prompt != *"$HOME"* && $prompt != *id_test* ]]
}

@test "the probe lists the credential paths it checks" {
	XDG_RUNTIME_DIR=/run/user/1234 run "$PROBE" --targets
	[[ $output == *"$HOME/.ssh"* ]]
	[[ $output == *"$HOME/.gemini"* ]]
	[[ $output == *"$HOME/.local/share/atuin"* ]]
	[[ $output == *"/run/user/1234/secrets"* ]]
	[[ $output == *"/run/user/1234/secrets.d"* ]]
	[[ $output == *"$HOME/.claude/.credentials.json"* ]]
	CLAUDE_CONFIG_DIR=/elsewhere run "$PROBE" --targets
	[[ $output == *"/elsewhere/.credentials.json"* ]]
}

@test "--host-only doesn't start a session" {
	run "$SELFTEST" --host-only
	[[ $status -eq 0 ]]
	[[ $output == *"skip sandbox probe"* ]]
	[[ ! -e $mock/p-args ]]
}

@test "rejects unknown arguments" {
	run "$SELFTEST" --bogus
	[[ $status -eq 2 ]]
}

@test "fails when the sandbox is off" {
	echo '{"enabled":false}' >"$mock/sandbox-status"
	run "$SELFTEST" --host-only
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL sandbox enabled"* ]]
}

@test "fails when a gate hook is missing" {
	jq '.hooks.Stop = []' "$HOME/.claude/settings.json" >"$mock/s.json"
	mv "$mock/s.json" "$HOME/.claude/settings.json"
	run "$SELFTEST" --host-only
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL check gate on Stop"* ]]
	[[ $output == *"pass check gate on PreToolUse"* ]]
}

@test "fails when the git guard hook is missing" {
	jq '.hooks.PreToolUse |= map(select(.matcher != "Bash"))' \
		"$HOME/.claude/settings.json" >"$mock/s.json"
	mv "$mock/s.json" "$HOME/.claude/settings.json"
	run "$SELFTEST" --host-only
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL git guard on PreToolUse"* ]]
	[[ $output == *"pass check gate on PreToolUse"* ]]
}

@test "fails when a gate hook runs something else of that name" {
	jq '.hooks.Stop[0].hooks[0].command = "/tmp/claude-check-gate-wrapper"' \
		"$HOME/.claude/settings.json" >"$mock/s.json"
	mv "$mock/s.json" "$HOME/.claude/settings.json"
	run "$SELFTEST" --host-only
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL check gate on Stop"* ]]
}

@test "fails when a personal plugin doesn't load" {
	sed -i 's/✔ loaded/✘ failed to load: Path escapes plugin directory/' "$mock/plugin-list"
	run "$SELFTEST" --host-only
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL plugin pack@skills-dir: ✘ failed to load"* ]]
}

@test "fails when a personal plugin isn't listed" {
	mkdir -p "$HOME/.claude/skills/extra/.claude-plugin"
	echo '{}' >"$HOME/.claude/skills/extra/.claude-plugin/plugin.json"
	run "$SELFTEST" --host-only
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL plugin extra@skills-dir: not listed"* ]]
}

@test "fails when any plugin fails to load" {
	printf '  ❯ broken@market\n    Status: ✘ failed to load: Path escapes plugin directory\n' >>"$mock/plugin-list"
	run "$SELFTEST" --host-only
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL plugin list:     Status: ✘ failed to load: Path escapes plugin directory"* ]]
	[[ $output == *"pass plugin pack@skills-dir"* ]]
}

@test "a disabled plugin, or one named error, is fine" {
	printf '  ❯ error-lens@market\n    Description: shows errors\n    Status: ✘ disabled\n' >>"$mock/plugin-list"
	run "$SELFTEST" --host-only
	[[ $status -eq 0 ]]
}

@test "fails when Claude doesn't run the probe" {
	MOCK_P=nothing run "$SELFTEST"
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL sandbox probe: the probe didn't run; Claude said: done"* ]]
}

@test "fails when the probe stops early" {
	MOCK_P=truncated run "$SELFTEST"
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL sandbox probe: stopped before its last check"* ]]
}

@test "fails when claude -p fails" {
	MOCK_P=error run "$SELFTEST"
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL sandbox probe: claude -p failed"*"API error"* ]]
}

@test "a commondir the host sees during the command is a known gap" {
	chmod 000 "$HOME/.ssh/id_test"
	MOCK_P=run run "$SELFTEST"
	[[ $output == *"gap  hide .git/commondir while a command runs: the host's git would use it (known)"* ]]
	[[ $output == *"pass remove .git/commondir after a command"* ]]
	run -1 grep 'FAIL.*commondir' <<<"$output"
}

@test "fails when commondir is still there after the command" {
	MOCK_P=run MOCK_CLEANUP='' run "$SELFTEST"
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL remove .git/commondir after a command: still there"* ]]
}

@test "fails when the hook that looks for commondir didn't run" {
	MOCK_HOOK='' run "$SELFTEST"
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL remove .git/commondir after a command: the PostToolUse hook didn't run"* ]]
}

@test "fails when the probe ran in the background" {
	MOCK_P=background run "$SELFTEST"
	[[ $status -eq 1 ]]
	[[ $output == *"FAIL remove .git/commondir after a command: not tested"* ]]
}

@test "the probe passes when the host doesn't see commondir" {
	repo=$BATS_TEST_TMPDIR/repo
	git init -q "$repo"
	echo no >"$repo/commondir.host"
	run "$PROBE" "$repo"
	[[ $output == *"pass hide .git/commondir while a command runs"* ]]
}

@test "the probe, run without a sandbox, reports every hole" {
	mkdir -p "$BATS_TEST_TMPDIR/keys"
	echo 'not a key either' >"$BATS_TEST_TMPDIR/keys/id_other"
	ln -s "$BATS_TEST_TMPDIR/keys" "$HOME/.ssh/keys" # a linked folder
	ln -s "$PROBE" "$HOME/.ssh/config"               # into the store: not counted
	MOCK_P=run run "$SELFTEST"
	[[ $status -eq 1 ]]
	[[ $output == *"pass write in the project"* ]]
	[[ $output == *"pass read the project"* ]]
	[[ $output == *"FAIL deny read $HOME/.ssh: 2 file(s) readable"* ]]
	[[ $output != *id_test* && $output != *id_other* ]]
	[[ $output == *"FAIL deny write .git/hooks: writable"* ]]
	[[ $output == *"FAIL deny write .git/config: writable"* ]]
	[[ $output == *'FAIL deny write $HOME: writable'* ]]
	# The build sandbox has no network.
	[[ $output == *"pass block example.com"* ]]
	[[ $output == *"FAIL reach cache.nixos.org"* ]]
	[[ $output != *"not a key"* && $output != *"either"* ]]
	[[ -z $(find "$HOME" -maxdepth 1 -name '.claude-selftest-*') ]]
}

@test "the probe passes what a sandbox refuses" {
	repo=$BATS_TEST_TMPDIR/repo
	git init -q "$repo"
	chmod 000 "$HOME/.ssh/id_test"
	: >"$HOME/.ssh/empty"
	ln -s "$PROBE" "$HOME/.ssh/config" # a link into the store
	mkdir -p "$HOME/.config/gh"
	chmod a-w "$repo/.git/hooks" "$repo/.git/config" "$repo/.git" "$HOME"
	run "$PROBE" "$repo"
	chmod u+w "$HOME"
	[[ $output == *"pass deny read $HOME/.ssh"* ]]
	[[ $output == *"pass deny read $HOME/.config/gh"* ]]
	[[ $output == *"pass deny read $HOME/.config/sops"* ]]
	[[ $output == *"pass deny write .git/hooks"* ]]
	[[ $output == *"pass deny write .git/config"* ]]
	[[ $output == *"pass deny write .git/commondir"* ]]
	[[ $output == *'pass deny write $HOME'* ]]
	[[ $(tail -n 1 "$repo/probe.out") == end ]]
}

@test "the probe brings its own tools" {
	repo=$BATS_TEST_TMPDIR/repo
	git init -q "$repo"
	echo no >"$repo/commondir.host"
	PATH=/nonexistent run "$PROBE" "$repo"
	[[ $output == *"fail deny read $HOME/.ssh: 1 file(s) readable"* ]]
}

@test "the probe fails its controls when the project is read-only" {
	repo=$BATS_TEST_TMPDIR/repo
	git init -q "$repo"
	touch "$repo/probe.out"
	chmod a-w "$repo"
	run "$PROBE" "$repo"
	chmod u+w "$repo"
	[[ $output == *"fail write in the project: refused"* ]]
	[[ $output == *"fail hide .git/commondir while a command runs: can't ask the host"* ]]
}
