#!/usr/bin/env bats
# Tests for the agy wrapper. $AGY is built to start `fake-agy`, which prints
# its arguments one per line.

setup() {
	export HOME=$BATS_TEST_TMPDIR/home AGY_GUARD_ROOT=$BATS_TEST_TMPDIR/root
	repo=$HOME/src/repo
	mkdir -p "$BATS_TEST_TMPDIR/bin" "$repo" "$HOME/.gemini/antigravity-cli" \
		"$AGY_GUARD_ROOT"/proc/sys/{kernel,user} \
		"$AGY_GUARD_ROOT/sys/kernel/security/apparmor/policy/profiles/agy.1"
	echo 1 >"$AGY_GUARD_ROOT/proc/sys/kernel/apparmor_restrict_unprivileged_userns"
	echo '{"model": "m", "permissions": {"allow": ["command(ls)"], "deny": ["read_file(/secret)"]}}' \
		>"$HOME/.gemini/antigravity-cli/settings.json"
	printf '#!%s\nprintf "%%s\\n" fake-agy "$@"\n' "$BASH" >"$BATS_TEST_TMPDIR/bin/fake-agy"
	chmod +x "$BATS_TEST_TMPDIR/bin/fake-agy"
	export PATH=$BATS_TEST_TMPDIR/bin:$PATH
	git init -q "$repo"
	cd "$repo"
}

# The settings a started session got.
settings() { grep -A1 -xF -- --settings <<<"$output" | tail -1; }
starts() {
	run "$AGY" "$@"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = fake-agy ]
	[ "${lines[1]}" = --no-server ]
	[ "${lines[2]}" = --sandbox ]
}
# refuses MESSAGE ARG...
refuses() {
	local message=$1
	shift
	run "$AGY" "$@"
	[ "$status" -eq 1 ]
	[[ $output == *"$message"* ]]
	[[ $output != *fake-agy* ]]
}

@test "starts sandboxed, with saved and workspace rules" {
	echo SECRET=1 >.env
	mkdir sub && echo SECRET=1 >sub/.env.local
	starts -p hello
	[ "${lines[-1]}" = --p=hello ]
	settings | jq -e --arg r "$repo" '
		.enableTerminalSandbox and .toolPermission == "proceed-in-sandbox"
		and .permissions.allow == ["command(ls)"]
		and (.permissions.deny | contains(["read_file(/secret)", "write_file(\($r)/.agents)",
			"write_file(\($r)/.claude)", "write_file(\($r)/.git)", "read_file(\($r)/.env)", "read_file(\($r)/sub/.env.local)"]))'
}

@test "creates the protected folders without git noticing" {
	starts
	for dir in .agents .agent _agents _agent .gemini .claude; do [ -d "$dir" ]; done
	[ -z "$(git status --porcelain)" ]
}

@test "refuses without the AppArmor profile, unless the kernel needs none" {
	rmdir "$AGY_GUARD_ROOT/sys/kernel/security/apparmor/policy/profiles/agy.1"
	refuses "AppArmor profile"
	echo 0 >"$AGY_GUARD_ROOT/proc/sys/kernel/apparmor_restrict_unprivileged_userns"
	starts
}

@test "refuses without user namespaces" {
	echo 0 >"$AGY_GUARD_ROOT/proc/sys/kernel/unprivileged_userns_clone"
	refuses "user namespaces"
}

@test "refuses options that weaken the session, however they are written" {
	for option in --dangerously-skip-permissions -dangerously-skip-permissions \
		--dangerously-skip-permissions=true --settings '--settings={}' --server; do
		refuses "isn't allowed here" "$option"
	done
	for option in --sandbox=false -no-server=false --allow-project-code=false; do
		refuses "can't be given a value" "$option"
	done
	refuses "unknown option" --new-in-this-version
	refuses "isn't allowed here" --model m --dangerously-skip-permissions
	for option in --hub --remote-control -remote-control=true --remote-agent --project=x; do
		refuses "isn't checked here" "$option"
	done
}

@test "takes the always-on options without passing them twice" {
	starts --sandbox --no-server --model m
	[ "$(grep -cxF -- --sandbox <<<"$output")" -eq 1 ]
}

@test "a prompt may say anything" {
	starts -p --dangerously-skip-permissions
	starts --prompt-interactive server
}

@test "an option's value can't hide the next option" {
	refuses "isn't allowed here" --model -p --dangerously-skip-permissions
	refuses "needs a value" --model
	starts --agent install --model=server
}

@test "refuses a folder outside a repository" {
	mkdir "$HOME/src/plain"
	refuses "git init" --add-dir ../plain
	cd "$HOME/src/plain"
	refuses "git init"
}

@test "refuses subcommands that get around the wrapper" {
	refuses "skip the checks" server start
	refuses "skip the checks" --log-file x remote-control
	refuses "skip the checks" acp
	refuses "skip the checks" agentview
	refuses "nixpkgs" update
}

@test "subcommands without a session need no sandbox" {
	rmdir "$AGY_GUARD_ROOT/sys/kernel/security/apparmor/policy/profiles/agy.1"
	run "$AGY" models
	[ "$status" -eq 0 ]
	[ "$output" = $'fake-agy\nmodels' ]
}

@test "refuses project files that run code, until allowed" {
	for file in .agents/hooks.json .agent/mcp_config.json _agents/plugins/x/plugin.json _agent/agents/a.md .gemini/config.json; do
		mkdir -p "$(dirname "$file")"
		echo '{}' >"$file"
		refuses "$(cut -d/ -f1,2 <<<"$file")"
		starts --allow-project-code
		[[ $output != *allow-project-code* ]]
		rm -r "${file%%/*}"
	done
}

@test "finds them above the folder it starts in, up to the repository" {
	mkdir -p .agents sub/deeper "$HOME/src/.agents"
	echo '{}' >"$HOME/src/.agents/hooks.json"
	cd sub/deeper
	starts
	echo '{}' >"$repo/.agents/hooks.json"
	refuses "$repo/.agents/hooks.json"
}

@test "skills and rules are fine" {
	mkdir -p .agents/skills/x .agents/rules
	echo x | tee .agents/skills/x/SKILL.md >.agents/rules/a.md
	starts
}

@test "checks and protects added folders too" {
	mkdir -p "$HOME/src/other/.agents"
	git init -q "$HOME/src/other"
	starts --add-dir ../other
	settings | jq -e --arg d "$HOME/src/other" '.permissions.deny | contains(["write_file(\($d)/.agents)"])'
	echo '{}' >"$HOME/src/other/.agents/hooks.json"
	refuses "other/.agents/hooks.json" --add-dir ../other
	refuses "other/.agents/hooks.json" --add-dir=../other
}

@test "refuses a protected folder that is a link" {
	ln -s /tmp .agents
	refuses "is a link"
}

@test "refuses the home directory and what holds it" {
	cd "$HOME"
	refuses "home directory"
	cd /
	refuses "home directory"
}

@test "refuses when the saved rules are missing or broken" {
	echo '{}' >"$HOME/.gemini/antigravity-cli/settings.json"
	refuses "no usable rules"
	echo '{' >"$HOME/.gemini/antigravity-cli/settings.json"
	refuses "no usable rules"
	rm "$HOME/.gemini/antigravity-cli/settings.json"
	refuses "no usable rules"
}
