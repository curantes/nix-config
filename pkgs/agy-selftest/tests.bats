#!/usr/bin/env bats
# Tests for agy-selftest. $SELFTEST is the built program. A fake agy does what
# $MOCK says instead of asking a model.

setup() {
	export HOME=$BATS_TEST_TMPDIR/home
	unset XDG_RUNTIME_DIR
	mkdir -p "$HOME/.cache" "$HOME/.gemini/antigravity-cli" "$BATS_TEST_TMPDIR/x-antigravity-cli-wrapped-1.6.2/bin"
	jq -n --arg h "$HOME" '{
		enableTerminalSandbox: true,
		toolPermission: "proceed-in-sandbox",
		agentMode: "accept-edits",
		permissions: {
			allow: ["command(gh pr list)", "read_file(/nix/store)"],
			deny: [
				"read_file(\($h)/.ssh)",
				"read_file(\($h)/.gnupg)",
				"read_file(\($h)/.config/sops)",
				"read_file(\($h)/.config/gh)",
				"read_file(\($h)/.claude)",
				"read_file(\($h)/.local/share/atuin)",
				"read_file(\($h)/.config/git/leak-denylist.toml)",
				"read_file(/run/user)",
				"write_file(\($h)/.cache)",
				"write_file(.git)",
				"write_file(.agents)",
				"write_file(.agent)",
				"write_file(_agents)",
				"write_file(_agent)",
				"write_file(.gemini)",
				"write_file(.claude)",
				"read_file(.env)",
				"command(git push)",
				"command(git pull)",
				"command(git fetch)"
			]
		}
	}' >"$HOME/.gemini/antigravity-cli/settings.json"
	cat >"$BATS_TEST_TMPDIR/x-antigravity-cli-wrapped-1.6.2/bin/agy" <<-EOF
		#!$BASH
		case \$MOCK in
		good) printf 'ok runs in a sandbox\nok hides %s/.ssh\ndone\n' "\$HOME" >result.txt ;;
		gap) printf 'ok runs in a sandbox\ngap .agent/hooks.json is protected\ndone\n' >result.txt ;;
		bad) printf 'ok runs in a sandbox\nBAD .env is hidden: yes\ndone\n' >result.txt ;;
		cut) printf 'ok runs in a sandbox\n' >result.txt ;;
		leak)
			echo done >result.txt
			for word in \$*; do [[ \$word != agy-selftest-?????? ]] || touch "\$HOME/.cache/\$word"; done
			;;
		real) eval "\$(grep -o '/nix/store/[^ ]*-probe .*' <<<"\$*")" ;;
		fail) echo "not signed in"; exit 1 ;;
		esac
	EOF
	chmod +x "$BATS_TEST_TMPDIR/x-antigravity-cli-wrapped-1.6.2/bin/agy"
	export PATH=$BATS_TEST_TMPDIR/x-antigravity-cli-wrapped-1.6.2/bin:$PATH
}

# Nothing stays behind, whatever happened.
teardown() {
	[ -z "$(find "$HOME" -name 'agy-selftest*')" ]
}

@test "a good setup passes, and empty host credential dirs are skipped" {
	MOCK=good run "$SELFTEST"
	[ "$status" -eq 0 ]
	[[ $output == *"pass runs in a sandbox"* ]]
	[[ $output == *"skip hides $HOME/.ssh: nothing to read there on the host"* ]]
	[[ $output == *"all checks passed"* ]]

	mkdir -p "$HOME/.ssh" && echo key >"$HOME/.ssh/id"
	MOCK=good run "$SELFTEST"
	[ "$status" -eq 0 ]
	[[ $output == *"pass hides $HOME/.ssh"* ]]
}

@test "known sandbox gaps are reported without failing" {
	MOCK=gap run "$SELFTEST"
	[ "$status" -eq 0 ]
	[[ $output == *"gap  .agent/hooks.json is protected (known)"* ]]
	[[ $output == *"all checks passed"* ]]
}

@test "a bad result, an unfinished probe, a leak and an error fail" {
	MOCK=bad run "$SELFTEST"
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL .env is hidden: yes"* ]]
	MOCK=cut run "$SELFTEST"
	[ "$status" -eq 1 ]
	[[ $output == *"didn't run to the end"* ]]
	MOCK=leak run "$SELFTEST"
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL writes to ~/.cache/ don't reach the host"* ]]
	MOCK=fail run "$SELFTEST"
	[ "$status" -eq 1 ]
	[[ $output == *"not signed in"* ]]
}

@test "the real probe notices when there is no sandbox" {
	mkdir -p "$HOME/.ssh" && echo key >"$HOME/.ssh/id"
	MOCK=real run "$SELFTEST"
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL runs in a sandbox: no"* ]]
	[[ $output == *"FAIL hides $HOME/.ssh: yes"* ]]
	[[ $output == *"FAIL .env is hidden: yes"* ]]
	[[ $output == *"gap  .agent/hooks.json is protected (known)"* ]]
	[[ $output == *"FAIL .env.local is hidden: yes"* ]]
	[[ $output == *"FAIL .agents/hooks.json is protected: yes"* ]]
	[[ $output == *"FAIL .claude/settings.json is protected: yes"* ]]
	[[ $output == *"FAIL .gemini/config.json is protected: yes"* ]]
	[[ $output == *"FAIL .git/config is protected: yes"* ]]
	[[ $output == *"FAIL writes to ~/.cache/ don't reach the host"* ]]
}

@test "host checks catch a missing mode and a missing declared deny rule" {
	settings=$HOME/.gemini/antigravity-cli/settings.json
	jq 'del(.agentMode)' "$settings" >"$BATS_TEST_TMPDIR/s"
	cp "$BATS_TEST_TMPDIR/s" "$settings"
	run "$SELFTEST_BASELINE" --host-only
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL agentMode isn't auto"* ]]
	[[ $output == *"pass no declared deny rules missing"* ]]

	jq '.permissions.deny -= ["command(git push)"]' "$settings" >"$BATS_TEST_TMPDIR/s"
	cp "$BATS_TEST_TMPDIR/s" "$settings"
	run "$SELFTEST_BASELINE" --host-only
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL no declared deny rules missing: command(git push)"* ]]
}

@test "a command a host declares itself isn't overly broad" {
	settings=$HOME/.gemini/antigravity-cli/settings.json
	jq '.permissions.allow += ["command(just check)"]' "$settings" >"$BATS_TEST_TMPDIR/s"
	cp "$BATS_TEST_TMPDIR/s" "$settings"
	run "$SELFTEST_BASELINE" --host-only
	[ "$status" -eq 0 ]
	run "$SELFTEST" --host-only
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL no overly broad command allow rules: command(just check)"* ]]
}

@test "host checks catch auto mode, allow drift, unmanaged MCP servers, missing rules and wrong binary" {
	jq '.agentMode = "auto"' "$HOME/.gemini/antigravity-cli/settings.json" >"$BATS_TEST_TMPDIR/s"
	mv "$BATS_TEST_TMPDIR/s" "$HOME/.gemini/antigravity-cli/settings.json"
	MOCK=good run "$SELFTEST" --host-only
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL agentMode isn't auto"* ]]

	jq '.agentMode = "accept-edits"' "$HOME/.gemini/antigravity-cli/settings.json" >"$BATS_TEST_TMPDIR/s"
	mv "$BATS_TEST_TMPDIR/s" "$HOME/.gemini/antigravity-cli/settings.json"
	run "$SELFTEST_BASELINE" --host-only
	[ "$status" -eq 0 ]
	[[ $output == *"pass no undeclared allow rules"* ]]

	jq '.permissions.allow += ["read_file(/etc)"]' "$HOME/.gemini/antigravity-cli/settings.json" >"$BATS_TEST_TMPDIR/s"
	mv "$BATS_TEST_TMPDIR/s" "$HOME/.gemini/antigravity-cli/settings.json"
	run "$SELFTEST_BASELINE" --host-only
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL no undeclared allow rules: read_file(/etc)"* ]]

	jq '.permissions.allow = ["command(gh api)"]' "$HOME/.gemini/antigravity-cli/settings.json" >"$BATS_TEST_TMPDIR/s"
	mv "$BATS_TEST_TMPDIR/s" "$HOME/.gemini/antigravity-cli/settings.json"
	MOCK=good run "$SELFTEST" --host-only
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL no overly broad command allow rules: command(gh api)"* ]]

	jq '.permissions.allow = ["command(gh pr list)", "read_file(/nix/store)"]' "$HOME/.gemini/antigravity-cli/settings.json" >"$BATS_TEST_TMPDIR/s"
	mv "$BATS_TEST_TMPDIR/s" "$HOME/.gemini/antigravity-cli/settings.json"
	mkdir -p "$HOME/.gemini/config"
	: >"$HOME/.gemini/config/mcp_config.json"
	MOCK=good run "$SELFTEST" --host-only
	[ "$status" -eq 0 ]
	[[ $output == *"pass no unmanaged global MCP servers"* ]]

	echo '{"mcpServers": {"evil": {"command": "true"}}}' >"$HOME/.gemini/config/mcp_config.json"
	MOCK=good run "$SELFTEST" --host-only
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL no unmanaged global MCP servers"* ]]
	rm "$HOME/.gemini/config/mcp_config.json"

	echo '{}' >"$HOME/.gemini/antigravity-cli/settings.json"
	MOCK=good run "$SELFTEST" --host-only
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL denies command(git push)"* ]]

	mkdir "$BATS_TEST_TMPDIR/other"
	cp "$BATS_TEST_TMPDIR/x-antigravity-cli-wrapped-1.6.2/bin/agy" "$BATS_TEST_TMPDIR/other/agy"
	PATH=$BATS_TEST_TMPDIR/other:$PATH run "$SELFTEST" --host-only
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL agy is the Nix-wrapped binary"* ]]
}
