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
	export MOCK=$mock MOCK_P=canned
	echo 'not a key' >"$HOME/.ssh/id_test"
	echo '{"name": "pack"}' >"$HOME/.claude/skills/pack/.claude-plugin/plugin.json"

	echo '{"enabled":true,"enabledSource":"settings"}' >"$mock/sandbox-status"
	jq -n '{hooks: (["SessionStart", "PreToolUse", "PostToolUse", "PostToolUseFailure", "Stop"]
		| map({key: ., value: [{hooks: [{type: "command",
			command: "/nix/store/x-claude-check-gate/bin/claude-check-gate"}]}]})
		| from_entries)}' >"$HOME/.claude/settings.json"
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
	# any sandbox), "nothing" doesn't run it, "error" fails.
	{
		printf '#!%s\n' "$BASH"
		cat <<-'EOF'
			case $1 in
			sandbox) cat "$MOCK/sandbox-status" ;;
			plugin) cat "$MOCK/plugin-list" ;;
			-p)
				printf '%s\n' "${@:3}" >"$MOCK/p-args"
				case $MOCK_P in
				canned) printf 'pass write in the project\npass deny read x\nend\n' >probe.out ;;
				truncated) printf 'pass write in the project\n' >probe.out ;;
				run) bash -c "$(tail -n 1 <<<"$2")" >/dev/null ;;
				nothing) ;;
				error)
					echo "API error" >&2
					exit 1
					;;
				esac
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
	[[ $output == *"pass plugin pack@skills-dir"* ]]
	[[ $output == *"pass deny read x"* ]]
	[[ $output == *'sandbox probe cost: $0.0042'* ]]
	[[ $output == *"all checks passed"* ]]
}

@test "allows only the probe, with Haiku, and names the credential files" {
	run "$SELFTEST"
	[[ $status -eq 0 ]]
	grep -qxF haiku "$mock/p-args"
	grep -qxF dontAsk "$mock/p-args"
	grep -qxF "Bash($PROBE *)" "$mock/p-args"
	grep -qxF Bash "$mock/p-args" # --tools
	# The prompt's last line is the command, credential file included.
	MOCK_P=run run "$SELFTEST"
	[[ $output == *"deny read $HOME/.ssh/id_test"* ]]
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

@test "the probe, run without a sandbox, reports every hole" {
	MOCK_P=run run "$SELFTEST"
	[[ $status -eq 1 ]]
	[[ $output == *"pass write in the project"* ]]
	[[ $output == *"pass read the project"* ]]
	[[ $output == *"FAIL deny read $HOME/.ssh/id_test: readable"* ]]
	[[ $output == *"FAIL deny write .git/hooks: writable"* ]]
	[[ $output == *"FAIL deny write .git/config: writable"* ]]
	[[ $output == *'FAIL deny write $HOME: writable'* ]]
	# The build sandbox has no network.
	[[ $output == *"pass block example.com"* ]]
	[[ $output == *"FAIL reach cache.nixos.org"* ]]
	[[ $output != *"not a key"* ]]
	[[ -z $(find "$HOME" -maxdepth 1 -name '.claude-selftest-*') ]]
}

@test "the probe passes what a sandbox refuses" {
	repo=$BATS_TEST_TMPDIR/repo
	git init -q "$repo"
	chmod 000 "$HOME/.ssh/id_test"
	chmod a-w "$repo/.git/hooks" "$repo/.git/config" "$HOME"
	run "$PROBE" "$repo" "$HOME/.ssh/id_test" "$HOME/.ssh/missing"
	chmod u+w "$HOME"
	[[ $output == *"pass deny read $HOME/.ssh/id_test"* ]]
	[[ $output == *"pass deny read $HOME/.ssh/missing"* ]]
	[[ $output == *"pass deny write .git/hooks"* ]]
	[[ $output == *"pass deny write .git/config"* ]]
	[[ $output == *'pass deny write $HOME'* ]]
	[[ $(tail -n 1 "$repo/probe.out") == end ]]
}

@test "the probe fails its controls when the project is read-only" {
	repo=$BATS_TEST_TMPDIR/repo
	git init -q "$repo"
	touch "$repo/probe.out"
	chmod a-w "$repo"
	run "$PROBE" "$repo"
	chmod u+w "$repo"
	[[ $output == *"fail write in the project: refused"* ]]
}
