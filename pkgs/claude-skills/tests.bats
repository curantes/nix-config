#!/usr/bin/env bats
# Tests for validate-skills ($VALIDATE): a clean plugin passes, and every
# way a pack could smuggle in code or permissions fails.

setup() {
	plugin=$BATS_TEST_TMPDIR/pack
	mkdir -p "$plugin/.claude-plugin" "$plugin/skills/alpha/references" "$plugin/skills/beta"
	cat >"$plugin/.claude-plugin/plugin.json" <<'EOF'
{"name": "pack", "version": "1.0.0", "description": "test", "license": "MIT",
 "skills": ["./skills/alpha", "./skills/beta"]}
EOF
	skill alpha
	skill beta
	echo 'More detail, with `inline code` and a ! mark.' >"$plugin/skills/alpha/references/more.md"
	echo 'echo template' >"$plugin/skills/alpha/template.sh"
}

# skill NAME [extra frontmatter line]
skill() {
	printf -- '---\nname: %s\ndescription: Use when testing.\n%s---\n\n# %s\n\nBody.\n' \
		"$1" "${2:+$2$'\n'}" "$1" >"$plugin/skills/$1/SKILL.md"
}

rejected() {
	run "$VALIDATE" "$plugin"
	[[ $status -ne 0 ]] || return 1
	if [[ -n ${1:-} && $output != *"$1"* ]]; then
		echo "expected '$1' in: $output"
		return 1
	fi
}

@test "a Markdown-only plugin passes" {
	run "$VALIDATE" "$plugin"
	[[ $status -eq 0 ]]
	[[ -z $output ]]
}

@test "several plugins are checked, and one bad one fails the run" {
	cp -r "$plugin" "$BATS_TEST_TMPDIR/good"
	echo '{}' >"$plugin/.mcp.json"
	run "$VALIDATE" "$BATS_TEST_TMPDIR/good" "$plugin"
	[[ $status -ne 0 ]]
}

@test "manifest keys beyond metadata and skills are rejected" {
	local key
	for key in hooks mcpServers lspServers commands agents outputStyles monitors; do
		jq --arg k "$key" '.[$k] = "./x"' "$plugin/.claude-plugin/plugin.json" >"$BATS_TEST_TMPDIR/m"
		cp "$BATS_TEST_TMPDIR/m" "$plugin/.claude-plugin/plugin.json"
		rejected "keys beyond metadata and skills: $key" || return 1
		jq --arg k "$key" 'del(.[$k])' "$plugin/.claude-plugin/plugin.json" >"$BATS_TEST_TMPDIR/m"
		cp "$BATS_TEST_TMPDIR/m" "$plugin/.claude-plugin/plugin.json"
	done
}

@test "a missing or broken manifest is rejected" {
	echo 'not json' >"$plugin/.claude-plugin/plugin.json"
	rejected "not valid JSON"
	rm "$plugin/.claude-plugin/plugin.json"
	rejected "no .claude-plugin/plugin.json"
}

@test "top-level hooks, MCP and other entries are rejected" {
	local entry
	for entry in hooks/hooks.json .mcp.json .lsp.json monitors/monitors.json bin/tool agents/a.md commands/c.md; do
		mkdir -p "$(dirname "$plugin/$entry")"
		echo '{}' >"$plugin/$entry"
		rejected "unexpected top-level entry ${entry%%/*}" || return 1
		rm -rf "${plugin:?}/${entry%%/*}"
	done
}

@test "extra files next to the manifest are rejected" {
	echo '{}' >"$plugin/.claude-plugin/marketplace.json"
	rejected "unexpected entry .claude-plugin/marketplace.json"
}

@test "hook, MCP and manifest files inside a skill are rejected" {
	local file
	for file in hooks.json .mcp.json mcp_config.json .lsp.json plugin.json settings.json; do
		echo '{}' >"$plugin/skills/alpha/$file"
		rejected "forbidden file skills/alpha/$file" || return 1
		rm "$plugin/skills/alpha/$file"
	done
	mkdir -p "$plugin/skills/alpha/.claude-plugin"
	rejected "forbidden file skills/alpha/.claude-plugin"
}

@test "symlinks are rejected" {
	ln -s /etc/passwd "$plugin/skills/alpha/link"
	rejected "symlink skills/alpha/link"
}

@test "skills missing from the manifest, or listed but absent, are rejected" {
	mkdir -p "$plugin/skills/gamma"
	skill gamma
	rejected "./skills/gamma isn't listed"
	rm -r "$plugin/skills/gamma" "$plugin/skills/beta"
	rejected "lists ./skills/beta, which doesn't exist"
}

@test "a skill without SKILL.md, or named differently, is rejected" {
	sed -i 's/^name: beta/name: other/' "$plugin/skills/beta/SKILL.md"
	rejected "skills/beta/SKILL.md is named 'other'"
	rm "$plugin/skills/beta/SKILL.md"
	rejected "skills/beta has no SKILL.md"
}

@test "skill frontmatter with hooks or allowed-tools is rejected" {
	skill alpha 'hooks:'
	rejected "sets hooks or allowed-tools"
	skill alpha 'allowed-tools: Bash(rm *)'
	rejected "sets hooks or allowed-tools"
}

@test "hooks or allowed-tools are rejected however the YAML key is written" {
	local line
	for line in '"allowed-tools": Bash' "'allowed-tools': Bash" 'allowed-tools : Bash' \
		'"hooks": {}' 'hooks :' 'allowed-tools:'; do
		skill alpha "$line"
		rejected "sets hooks or allowed-tools" || {
			echo "accepted: $line"
			return 1
		}
	done
}

@test "frontmatter that isn't a YAML mapping is rejected" {
	printf -- '---\nname: [alpha\n---\n\nBody.\n' >"$plugin/skills/alpha/SKILL.md"
	rejected "no frontmatter that parses"
	printf '# No frontmatter\n' >"$plugin/skills/alpha/SKILL.md"
	rejected "skills/alpha/SKILL.md"
}

@test "quoted names are read as YAML" {
	printf -- "---\nname: 'alpha'\ndescription: \"Use when: testing\"\n---\n\nBody.\n" >"$plugin/skills/alpha/SKILL.md"
	run "$VALIDATE" "$plugin"
	[[ $status -eq 0 ]]
}

@test "hooks mentioned in a skill's body are fine" {
	printf -- '---\nname: alpha\ndescription: x\n---\n\nhooks: are discussed here\nallowed-tools: too\n' \
		>"$plugin/skills/alpha/SKILL.md"
	run "$VALIDATE" "$plugin"
	[[ $status -eq 0 ]]
}

@test "shell commands run on load are rejected, in SKILL.md and references" {
	echo 'Branch: !`git branch --show-current`' >>"$plugin/skills/alpha/SKILL.md"
	rejected "skills/alpha/SKILL.md runs a shell command when loaded"
	skill alpha
	echo 'Status: !`git status`' >>"$plugin/skills/alpha/references/more.md"
	rejected "skills/alpha/references/more.md runs a shell command"
	echo 'Status: plain' >"$plugin/skills/alpha/references/more.md"
	local fence
	for fence in '```!' '  ```!' '````!' '``` !' '~~~!'; do
		skill alpha
		printf '%s\ngit status\n```\n' "$fence" >>"$plugin/skills/alpha/SKILL.md"
		rejected "skills/alpha/SKILL.md runs a shell command" || {
			echo "accepted fence: $fence"
			return 1
		}
	done
}

@test "ordinary code blocks and exclamation marks are fine" {
	printf '```bash\ngit status\n```\n\nDone! Really!\n' >>"$plugin/skills/alpha/SKILL.md"
	run "$VALIDATE" "$plugin"
	[[ $status -eq 0 ]]
}

@test "a plugin without skills is rejected" {
	rm -r "$plugin/skills/alpha" "$plugin/skills/beta"
	jq '.skills = []' "$plugin/.claude-plugin/plugin.json" >"$BATS_TEST_TMPDIR/m"
	cp "$BATS_TEST_TMPDIR/m" "$plugin/.claude-plugin/plugin.json"
	rejected "no skills"
}
