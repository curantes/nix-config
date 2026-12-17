# claude-check-gate: a Claude Code hook that won't let a session finish
# while the project's checks haven't run on its final working tree.
#
# One command for five events (wired up in programs/claude-code.nix):
#   SessionStart        remember the working tree the session starts from
#   PreToolUse          the same for a repository the session enters later
#                       (a worktree, a sibling repo); before the check
#                       command, remember the tree it is about to check
#   PostToolUse         the check passed: if the tree is still the one it
#                       started on, remember that it passed on it
#   PostToolUseFailure  the same, but it failed
#   Stop                block the finish in every repository whose tree
#                       changed since the session entered it and hasn't
#                       passed the check since
#
# Trees are compared by hash (git add + write-tree into a shadow git dir,
# index and object store under $XDG_STATE_HOME, so the repository is left
# alone), and so edits made through Bash or by subagents count as well.
# Hooks run outside Claude Code's sandbox, so this script runs git plumbing
# only, never the check or anything else from the repository: Claude runs
# the check, inside the sandbox (or as one of its excluded commands). The
# hashing git never reads the repository's own config, which sandboxed
# commands can write in a nested repository (or redirect with
# .git/commondir): core.fsmonitor or a clean filter there would otherwise
# run code here, outside the sandbox.
#
# New empty files (and links to /dev/null) don't count as changes: those
# are the placeholders the sandbox puts at protected names (.bashrc,
# .gitmodules, .claude/settings.json, ...) while a command runs, so the
# tree would otherwise change between any two hooks. A real empty file
# rarely changes what the check sees.
#
# The check command is the repository's git config claude.checkCommand
# when set: a run counts only if it is those words exactly, under the same
# rules (no chaining, redirection or substitution). Else it is `just check`
# when a justfile has a `check` recipe that runs without arguments (every
# parameter has a default or is `*variadic`), else `nix flake check` when
# there is a flake.nix, else there is none and Stop only warns. Changes to Markdown files and docs/ alone need no check.
# Unchecked changes block a finish at most $max_blocks times per tree, then
# Stop lets Claude finish and warns the user, so a check that can't run
# (permission denied, no nix) doesn't loop an unattended session forever.
# Opt a repository out with: git config claude.checkGate false
# Name its check with:        git config claude.checkCommand "just lint"
# (.git/config is read-only inside the sandbox, so Claude can't do either.)

max_blocks=3

input=$(cat)
field() { jq -r "$1 // empty" <<<"$input"; }

event=$(field .hook_event_name)
session=$(field .session_id)
cwd=$(field .cwd)
[[ -n $event && -n $session ]] || exit 0

state_root=${XDG_STATE_HOME:-$HOME/.local/state}/claude-check-gate
session_dir=$state_root/${session//[^A-Za-z0-9_-]/_}

toplevel() {
	[[ -n $1 ]] || return 1
	local top
	top=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || return 1
	realpath -e "$top"
}

# use_repo TOP: point top, state and the shadow git at a repository.
use_repo() {
	top=$1
	state=$session_dir/$(printf '%s' "$top" | sha256sum | cut -c1-16)
	objects=$(git -C "$top" rev-parse --path-format=absolute --git-path objects 2>/dev/null) || return 1
	real_index=$(git -C "$top" rev-parse --path-format=absolute --git-path index 2>/dev/null) || return 1
	exclude=$(git -C "$top" rev-parse --path-format=absolute --git-path info/exclude 2>/dev/null) || return 1
}

enabled() {
	[[ $(git -C "$top" config --type=bool --get claude.checkGate 2>/dev/null || echo true) == true ]]
}

# git on the repository's work tree, but with our own git dir: only the
# user's global config applies, never the repository's.
shadow_git() {
	GIT_DIR=$state/git GIT_WORK_TREE=$top GIT_INDEX_FILE=${index_file:-$state/index} \
		GIT_OBJECT_DIRECTORY=$state/objects GIT_ALTERNATE_OBJECT_DIRECTORIES=$objects \
		GIT_CONFIG_NOSYSTEM=1 git -C "$top" "$@"
}

# Take new empty files and links to /dev/null (the sandbox's placeholders)
# out of the shadow index, unless the repository's own index has them.
drop_placeholders() {
	local -a found=() tracked=()
	local entry path empty_blob devnull_blob
	empty_blob=$(shadow_git hash-object --stdin </dev/null) || return 1
	devnull_blob=$(printf /dev/null | shadow_git hash-object --stdin) || return 1
	while IFS= read -r -d '' entry; do
		found+=("${entry#*$'\t'}")
	done < <(shadow_git ls-files -s -z |
		grep -zE "^(100644 $empty_blob|100755 $empty_blob|120000 $devnull_blob) ")
	((${#found[@]})) || return 0
	if [[ -f $real_index ]]; then
		mapfile -d '' tracked < <(index_file=$real_index GIT_LITERAL_PATHSPECS=1 \
			shadow_git ls-files -z -- "${found[@]}")
	fi
	local -A keep=()
	for path in "${tracked[@]}"; do keep[$path]=1; done
	for path in "${found[@]}"; do
		[[ -n ${keep[$path]:-} ]] || printf '%s\0' "$path"
	done | shadow_git update-index -z --force-remove --stdin
}

# Hash of the working tree as `git add --all` would stage it, so ignored
# files don't count. The shadow index starts as a copy of the real one and
# then keeps git's stat cache, so unchanged files aren't read again. New
# blobs go to the shadow object store, not .git/objects. Files git can't
# add (unreadable, sockets) are skipped, not fatal. Serialised per
# repository: parallel tool calls fire hooks at the same time.
tree() {
	(
		flock 9
		# Same object format as the repository, whose index and objects it reads.
		if [[ ! -d $state/git ]]; then
			git init -q --bare --object-format="$(git -C "$top" rev-parse --show-object-format)" \
				"$state/git" >/dev/null 2>&1 || return 1
		fi
		mkdir -p "$state/git/info"
		# The repository's ignore rules, read as plain data.
		if [[ -f $exclude ]]; then
			cp "$exclude" "$state/git/info/exclude"
		else
			: >"$state/git/info/exclude"
		fi
		if [[ ! -f $state/index && -f $real_index ]]; then
			cp "$real_index" "$state/index"
			# A split index (core.splitIndex) names a shared index that git
			# looks for next to the index file: bring it along, then merge
			# it in. (The real index, read in place, finds its own.)
			cp "${real_index%/*}"/sharedindex.* "$state/" 2>/dev/null || true
			shadow_git update-index --no-split-index >/dev/null 2>&1 || rm -f "$state/index"
		fi
		shadow_git add --all --ignore-errors -- . >/dev/null 2>&1 || true
		drop_placeholders >/dev/null 2>&1 || true
		shadow_git write-tree 2>/dev/null
	) 9>"$state/lock"
}

# Start watching the current repository: remember its tree, unless the
# session already did (a resumed or compacted session keeps its start).
track() {
	enabled || return 0
	[[ -f $state/start ]] && return 0
	mkdir -p "$state/objects"
	printf '%s\n' "$top" >"$state/top"
	local t
	if t=$(tree); then
		echo "$t" >"$state/start"
	fi
}

# Whether justfile FILE has a `check` recipe (optionally quiet; not a
# `check := ...` assignment) that plain `just check` can run: each of its
# parameters has a default or is `*variadic`. Strings, backticks and
# (expressions) are blanked first, so spaces, colons and `=` inside
# defaults don't count.
runnable_check_recipe() {
	local line word required
	local -a params
	# shellcheck disable=SC2016 # the backticks are sed's, not the shell's
	while IFS= read -r line; do
		[[ $line =~ ^@?check(([[:space:]][^:]*)?):([^=]|$) ]] || continue
		read -ra params <<<"${BASH_REMATCH[1]}"
		required=false
		for word in "${params[@]}"; do
			[[ $word == *=* || $word == \** ]] || required=true
		done
		[[ $required == true ]] || return 0
	done < <(sed -E -e 's/"([^"\\]|\\.)*"/S/g' -e "s/'[^']*'/S/g" -e 's/`[^`]*`/S/g' \
		-e ':p' -e 's/\([^()]*\)/S/' -e 'tp' -e 's/[[:space:]]*=[[:space:]]*/=/g' "$1")
	return 1
}

# Sets expected to the current repository's check command (empty if it has
# none) and exact to whether it came from claude.checkCommand, which a run
# must match word for word.
check_command() {
	local f
	exact=false
	if expected=$(git -C "$top" config --get claude.checkCommand 2>/dev/null) &&
		[[ $expected == *[![:space:]]* ]]; then
		exact=true
		return
	fi
	expected=""
	for f in justfile Justfile .justfile; do
		[[ -f $top/$f ]] || continue
		if runnable_check_recipe "$top/$f"; then
			expected="just check"
			return
		fi
	done
	if [[ -f $top/flake.nix ]]; then
		expected="nix flake check"
	fi
}

# Whether a command line is plain words: no chaining, redirection,
# substitution, quotes or escapes.
plain_words() {
	[[ $1 != *[$'\n'\;\&\|\<\>\$\`\(\)\{\}\\\'\"]* ]]
}

# Whether a Bash command is exactly the check in expected (and exact): plain
# words (`nix flake check || true` must not count), the same words as the
# check, except that a detected `nix flake check` may add flags that don't
# skip anything (`--no-build` would).
is_check() {
	local cmd=$1 word
	local -a words want
	plain_words "$cmd" || return 1
	read -ra words <<<"$cmd"
	if [[ $exact == false && $expected == "nix flake check" ]]; then
		[[ ${#words[@]} -ge 3 && ${words[0]} == nix && ${words[1]} == flake && ${words[2]} == check ]] || return 1
		for word in "${words[@]:3}"; do
			case $word in
			-L | --print-build-logs | --keep-going | --show-trace | --all-systems | -v | -vv | -vvv | --verbose) ;;
			*) return 1 ;;
			esac
		done
		return 0
	fi
	read -ra want <<<"$expected"
	((${#want[@]})) && [[ "${words[*]}" == "${want[*]}" ]]
}

# Sets expected when this tool call runs the current repository's check in
# the foreground, from its root (a subdirectory may hold its own flake.nix
# or justfile, with a different check).
runs_check() {
	[[ $(field .tool_name) == Bash ]] || return 1
	# A backgrounded command reports "success" as soon as it starts.
	[[ $(field .tool_input.run_in_background) != true ]] || return 1
	[[ $(realpath -e "$cwd" 2>/dev/null) == "$top" ]] || return 1
	enabled || return 1
	check_command
	[[ -n $expected ]] && is_check "$(field .tool_input.command)"
}

# Decide about one repository at Stop: sets verdict to ok, warn or block,
# and message.
judge() {
	local current start changed path code result checked blocked_tree blocked_count
	verdict=ok message=""
	enabled || return 0
	[[ -f $state/start ]] || return 0
	if ! current=$(tree); then
		verdict=warn message="couldn't hash the working tree of $top, so its changes weren't checked."
		return 0
	fi
	start=$(<"$state/start")
	[[ $current != "$start" ]] || return 0

	# Documentation-only changes need no check. If a tree can't be read,
	# treat everything as changed code.
	if changed=$(shadow_git diff-tree -r --name-only "$start" "$current" 2>/dev/null); then
		code=false
		while IFS= read -r path; do
			case $path in
			*.md | docs/*) ;;
			*) code=true ;;
			esac
		done <<<"$changed"
		[[ $code == true ]] || return 0
	fi

	check_command
	if [[ -z $expected ]]; then
		verdict=warn message="$top has no claude.checkCommand, no \`just check\` recipe that runs without arguments and no flake.nix, so its changes weren't checked."
		return 0
	fi
	if [[ $exact == true ]] && ! plain_words "$expected"; then
		verdict=warn message="claude.checkCommand in $top isn't a plain command (it chains, redirects, quotes or substitutes), so no run of it counts and its changes weren't checked: $expected"
		return 0
	fi

	result="" checked=""
	if [[ -f $state/last ]]; then
		read -r result checked <"$state/last"
	fi
	if [[ $checked == "$current" && $result == pass ]]; then
		return 0
	fi
	if [[ $checked == "$current" && $result == fail ]]; then
		if [[ $(field .stop_hook_active) == true ]]; then
			verdict=warn message="\`$expected\` fails on the final working tree of $top."
		else
			verdict=block message="\`$expected\` failed on the current working tree of $top. Fix what it reports and rerun it. If it can't pass here, tell the user what fails and why, then finish."
		fi
		return 0
	fi

	blocked_tree="" blocked_count=0
	if [[ -f $state/blocked ]]; then
		read -r blocked_tree blocked_count <"$state/blocked"
	fi
	[[ $blocked_tree == "$current" ]] || blocked_count=0
	if ((blocked_count >= max_blocks)); then
		verdict=warn message="Claude finished without running \`$expected\` on the changes in $top."
		if [[ $exact == false ]]; then
			message+=" If it can't run in Claude's sandbox, name a check that can: git -C $top config claude.checkCommand '<command>'"
		fi
		return 0
	fi
	echo "$current $((blocked_count + 1))" >"$state/blocked"
	verdict=block message="Files in $top changed since \`$expected\` last passed in this session. Run \`$expected\` in the foreground as a standalone command from $top (nothing chained to it) and fix what it reports before you finish."
}

case $event in
SessionStart)
	# Forget sessions untouched for 30 days.
	find "$state_root" -mindepth 1 -maxdepth 1 -type d -mtime +30 -exec rm -rf {} + 2>/dev/null || true
	for dir in "${CLAUDE_PROJECT_DIR:-}" "$cwd"; do
		if t=$(toplevel "$dir"); then
			use_repo "$t" || continue
			track
		fi
	done
	;;

PreToolUse)
	t=$(toplevel "$cwd") || exit 0
	use_repo "$t" || exit 0
	track
	if [[ -f $state/start ]] && runs_check; then
		tree >"$state/pending" || rm -f "$state/pending"
	fi
	;;

PostToolUse | PostToolUseFailure)
	t=$(toplevel "$cwd") || exit 0
	use_repo "$t" || exit 0
	[[ -f $state/start ]] || exit 0
	# An interrupted run proves nothing either way.
	[[ $(field .is_interrupt) != true && $(field .tool_response.interrupted) != true ]] || exit 0
	runs_check || exit 0
	[[ -f $state/pending ]] || exit 0
	before=$(<"$state/pending")
	rm -f "$state/pending"
	# Files changed while the check ran: it didn't check this tree.
	after=$(tree) || exit 0
	[[ $after == "$before" ]] || exit 0
	if [[ $event == PostToolUse ]]; then
		echo "pass $after" >"$state/last"
	else
		echo "fail $after" >"$state/last"
	fi
	;;

Stop)
	if t=$(toplevel "${CLAUDE_PROJECT_DIR:-$cwd}"); then
		# No SessionStart seen (the gate was installed mid-session): start
		# counting from here.
		if use_repo "$t"; then
			track
		fi
	fi
	[[ -d $session_dir ]] || exit 0
	blocks=() warnings=()
	for top_file in "$session_dir"/*/top; do
		[[ -f $top_file ]] || continue
		t=$(<"$top_file")
		[[ -d $t ]] || continue
		# The sandbox can write .git/commondir, which points every git run
		# outside it (yours, the status line, hooks) at another config and
		# hooks. A repository's own .git directory never has one.
		if [[ -d $t/.git && ! -L $t/.git && -e $t/.git/commondir ]]; then
			warnings+=("claude-check-gate: $t/.git/commondir exists, so git in $t now runs another git dir's config and hooks. Check it before running git there.")
		fi
		use_repo "$t" || continue
		judge
		case $verdict in
		block) blocks+=("$message") ;;
		warn) warnings+=("claude-check-gate: $message") ;;
		esac
	done
	if ((${#blocks[@]})); then
		jq -n --arg r "$(printf '%s\n' "${blocks[@]}")" --arg m "$(printf '%s\n' "${warnings[@]}")" \
			'{decision: "block", reason: $r} + (if $m == "" then {} else {systemMessage: $m} end)'
	elif ((${#warnings[@]})); then
		jq -n --arg m "$(printf '%s\n' "${warnings[@]}")" '{systemMessage: $m}'
	fi
	;;
esac
