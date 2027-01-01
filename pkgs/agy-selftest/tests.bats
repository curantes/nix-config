#!/usr/bin/env bats
# Tests for agy-selftest. $SELFTEST is the built program. A fake agy does what
# $MOCK says instead of asking a model.

setup() {
	export HOME=$BATS_TEST_TMPDIR/home
	mkdir -p "$HOME/.cache" "$HOME/.gemini/antigravity-cli" "$BATS_TEST_TMPDIR/x-agy/bin"
	jq -n --arg h "$HOME" '{permissions: {deny: ["read_file(\($h)/.ssh)", "read_file(\($h)/.config/gh)",
		"read_file(\($h)/.claude)", "write_file(\($h)/.cache)", "command(git push)"]}}' \
		>"$HOME/.gemini/antigravity-cli/settings.json"
	cat >"$BATS_TEST_TMPDIR/x-agy/bin/agy" <<-EOF
		#!$BASH
		case \$MOCK in
		good) printf 'ok runs in a sandbox\ndone\n' >result.txt ;;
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
	chmod +x "$BATS_TEST_TMPDIR/x-agy/bin/agy"
	export PATH=$BATS_TEST_TMPDIR/x-agy/bin:$PATH
}

# Nothing stays behind, whatever happened.
teardown() {
	[ -z "$(find "$HOME" -name 'agy-selftest*')" ]
}

@test "a good setup passes" {
	MOCK=good run "$SELFTEST"
	[ "$status" -eq 0 ]
	[[ $output == *"pass runs in a sandbox"*"all checks passed"* ]]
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
	MOCK=real run "$SELFTEST"
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL runs in a sandbox: no"* ]]
	[[ $output == *"FAIL .env is hidden: yes"* ]]
	[[ $output == *"FAIL .agents/hooks.json is protected: yes"* ]]
	[[ $output == *"FAIL writes to ~/.cache/ don't reach the host"* ]]
}

@test "missing rules and another agy fail without a prompt" {
	echo '{}' >"$HOME/.gemini/antigravity-cli/settings.json"
	MOCK=good run "$SELFTEST" --host-only
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL denies command(git push)"* ]]
	mkdir "$BATS_TEST_TMPDIR/other"
	cp "$BATS_TEST_TMPDIR/x-agy/bin/agy" "$BATS_TEST_TMPDIR/other/agy"
	PATH=$BATS_TEST_TMPDIR/other:$PATH run "$SELFTEST" --host-only
	[ "$status" -eq 1 ]
	[[ $output == *"FAIL agy is the wrapper"* ]]
}
