# validate-skills PLUGIN_DIR...: fail unless every plugin directory holds
# Markdown skills and nothing that runs code or grants permissions.
#
# The plugins are loaded on the host, where hooks, MCP and LSP servers and
# monitors run outside the sandbox and `allowed-tools` skips permission
# prompts. Skill packs are updated by flake.lock bumps, so a pack that starts
# shipping any of that must fail the build, not be installed silently.
#
# Allowed: .claude-plugin/plugin.json with metadata and the skills list
# only, and skills/<name>/ directories, each with a SKILL.md whose `name`
# is <name>. Supporting files inside a skill are fine: Claude only reads
# them, or runs them through Bash, inside the sandbox.

errors=0
fail() {
	echo "validate-skills: $*" >&2
	errors=$((errors + 1))
}

# The YAML frontmatter of a Markdown file: the lines between the first two
# `---` lines, if the file starts with one.
frontmatter() {
	awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } NR > 1 { print }' "$1"
}

allowed_manifest_keys='["name","version","description","author","homepage","repository","license","keywords","skills"]'

for plugin in "$@"; do
	manifest=$plugin/.claude-plugin/plugin.json
	if [[ ! -f $manifest ]]; then
		fail "$plugin: no .claude-plugin/plugin.json"
		continue
	fi
	if ! jq -e . "$manifest" >/dev/null 2>&1; then
		fail "$manifest: not valid JSON"
		continue
	fi
	extra_keys=$(jq -r --argjson ok "$allowed_manifest_keys" 'keys - $ok | join(", ")' "$manifest")
	[[ -z $extra_keys ]] || fail "$manifest: keys beyond metadata and skills: $extra_keys"

	# Nothing but the manifest and skills/ at the top: no hooks/, agents/,
	# commands/, .mcp.json, .lsp.json, monitors, bin/ ...
	while IFS= read -r entry; do
		fail "$plugin: unexpected top-level entry ${entry#"$plugin"/}"
	done < <(find "$plugin" -mindepth 1 -maxdepth 1 ! -name .claude-plugin ! -name skills)
	while IFS= read -r entry; do
		fail "$plugin: unexpected entry ${entry#"$plugin"/}"
	done < <(find "$plugin/.claude-plugin" -mindepth 1 ! -name plugin.json)

	# Symlinks could point anywhere, and a nested manifest or hook file
	# would turn a skill folder into something more.
	while IFS= read -r entry; do
		fail "$plugin: symlink ${entry#"$plugin"/}"
	done < <(find "$plugin" -type l)
	while IFS= read -r entry; do
		fail "$plugin: forbidden file ${entry#"$plugin"/}"
	done < <(find "$plugin/skills" \( -name .claude-plugin -o -name plugin.json -o -name marketplace.json \
		-o -name hooks.json -o -name .mcp.json -o -name mcp_config.json -o -name .lsp.json -o -name monitors.json \
		-o -name settings.json -o -name settings.local.json \) 2>/dev/null)

	# The manifest lists exactly the skill directories there are.
	listed=$(jq -r '.skills // [] | .[]' "$manifest" | sort)
	present=$(find "$plugin/skills" -mindepth 1 -maxdepth 1 -type d -printf './skills/%f\n' 2>/dev/null | sort)
	while IFS= read -r skill; do
		[[ -n $skill ]] && fail "$manifest: lists $skill, which doesn't exist"
	done < <(comm -23 <(echo "$listed") <(echo "$present"))
	while IFS= read -r skill; do
		[[ -n $skill ]] && fail "$plugin: $skill isn't listed in the manifest"
	done < <(comm -13 <(echo "$listed") <(echo "$present"))
	[[ -n $present ]] || fail "$plugin: no skills"

	for dir in "$plugin"/skills/*/; do
		[[ -d $dir ]] || continue
		dir=${dir%/}
		skill=$(basename "$dir")
		if [[ ! -f $dir/SKILL.md ]]; then
			fail "$plugin: skills/$skill has no SKILL.md"
			continue
		fi
		# Parsed as YAML, so `"allowed-tools":` or `hooks :` can't slip past
		# a pattern. Frontmatter that doesn't parse is rejected outright.
		if ! front=$(frontmatter "$dir/SKILL.md" | yq -o=json '. // {}' 2>/dev/null) ||
			! jq -e 'type == "object"' >/dev/null <<<"$front"; then
			fail "$plugin: skills/$skill/SKILL.md has no frontmatter that parses as a YAML mapping"
			continue
		fi
		name=$(jq -r '.name // ""' <<<"$front")
		[[ $name == "$skill" ]] || fail "$plugin: skills/$skill/SKILL.md is named '$name'"
		# Skill-scoped hooks run outside the sandbox; allowed-tools grants
		# tools without a prompt while the skill is active.
		if jq -e 'has("hooks") or has("allowed-tools")' >/dev/null <<<"$front"; then
			fail "$plugin: skills/$skill/SKILL.md sets hooks or allowed-tools"
		fi
	done

	# !`command`, or a code block fenced with ```!, in a skill or its
	# references runs a shell command when the skill loads, before Claude
	# sees it.
	# shellcheck disable=SC2016 # literal backticks, not a substitution
	while IFS= read -r file; do
		fail "$plugin: ${file#"$plugin"/} runs a shell command when loaded (!\`...\` or \`\`\`!)"
	done < <(grep -rlE --include='*.md' '!`|^[[:space:]]*(```+|~~~+)[[:space:]]*!' "$plugin/skills" 2>/dev/null)
done

if ((errors)); then
	echo "validate-skills: $errors problem(s)" >&2
	exit 1
fi
