# claude-git-guard: a PreToolUse hook for the git commands Claude Code runs
# outside its sandbox (`git push/pull/fetch *` in excludedCommands, so they
# can reach the credential helper and SSH keys).
#
# Outside the sandbox, git runs whatever the repository tells it to: hooks,
# core.fsmonitor, core.sshCommand, remote.*.uploadpack and more. The sandbox
# keeps .git/hooks and .git/config read-only only in the session's project,
# so the same command in any other repository (one nested in the project,
# one in $TMPDIR, a submodule) could run code the sandbox wrote. So this hook
# denies every git push/pull/fetch unless all of these hold:
#
# - it is one plain command: `git <push|pull|fetch> <args>` with no
#   chaining, redirection, substitution, quoting or globs, and no options
#   before the subcommand (`git -c ...`);
# - it runs in the session's project repository: the git dir it resolves to
#   is the project's .git directory as it was at SessionStart, which has no
#   commondir file (a commondir file would point git at another config and
#   hooks);
# - every option is on a short allowlist (no --upload-pack, --receive-pack,
#   --exec, --repo, abbreviations of them, or combined short flags), and
#   push may not skip the pre-push hook (--no-verify): leak-guard runs there;
# - the repository argument, if any, is a remote configured in the project
#   (not a path or URL), and the other arguments look like refspecs;
# - the remotes it may use point at network URLs, not local paths (git
#   would run upload-pack/receive-pack, and its hooks, in that repository);
# - fetch and pull pass --no-recurse-submodules (fetching a submodule runs
#   git in its git dir, which the sandbox can write).
#
# Everything else that matches is denied with a reason that tells Claude
# how to fix it or to ask the user to run it. The hook reads the
# repository's config only to resolve paths and remotes; it runs no git
# command that could run code from it.

input=$(cat)
field() { jq -r "$1 // empty" <<<"$input"; }

event=$(field .hook_event_name)
session=$(field .session_id)
cwd=$(field .cwd)
project=${CLAUDE_PROJECT_DIR:-}
state_root=${XDG_STATE_HOME:-$HOME/.local/state}/claude-git-guard
state=$state_root/${session//[^A-Za-z0-9_-]/_}

# The project's git dir, resolved now. Remembered at SessionStart (and kept
# on resume), so a .git the sandbox creates later can't take its place.
project_git_dir() {
	local dir
	[[ -n $project ]] || return 1
	dir=$(git -C "$project" rev-parse --path-format=absolute --git-dir 2>/dev/null) || return 1
	realpath -e -- "$dir" 2>/dev/null
}

if [[ $event == SessionStart ]]; then
	[[ -n $session ]] || exit 0
	# Forget sessions untouched for 30 days.
	find "$state_root" -mindepth 1 -maxdepth 1 -type d -mtime +30 -exec rm -rf {} + 2>/dev/null || true
	if [[ ! -f $state/git-dir ]] && dir=$(project_git_dir); then
		mkdir -p "$state"
		printf '%s\n' "$dir" >"$state/git-dir"
	fi
	exit 0
fi

[[ $(field .tool_name) == Bash ]] || exit 0
cmd=$(field .tool_input.command)

# Only commands that may run a network git subcommand concern us: git (at
# the start of a word, after any wrapper or keyword: `if`, `nice`, ...),
# any global options, then push, pull or fetch. Quote characters and
# backslashes are dropped first (`git "push"` and `\git push` are the same
# command to the shell). This also catches text that merely mentions
# `git push` in a quoted argument; such commands are denied below, on the
# safe side.
segments=$(tr -d "'\"\\\\" <<<"$cmd")
grep -Eq '(^|[^[:alnum:]_.-])git([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+(push|pull|fetch)([^[:alnum:]_-]|$)' <<<"$segments" || exit 0

deny() {
	jq -n --arg r "claude-git-guard: $1" '{
		hookSpecificOutput: {
			hookEventName: "PreToolUse",
			permissionDecision: "deny",
			permissionDecisionReason: $r
		}
	}'
	exit 0
}
ask_user="If it's needed anyway, ask the user to run it themselves with \`!\`."

# 1. One plain command.
if [[ $cmd == *[$'\n'\;\&\|\<\>\$\`\(\)\{\}\\\'\"\*\?\[\]\~\#\!]* ]]; then
	deny "git push/pull/fetch run outside the sandbox, so they must be a single plain command: no chaining, redirection, substitution, quotes or globs. Run it on its own. If git push/pull/fetch only appears in text (a commit message, say), put the text in a file (git commit -F FILE)."
fi
read -ra words <<<"$cmd"
if [[ ${words[0]:-} != git || ! ${words[1]:-} =~ ^(push|pull|fetch)$ ]]; then
	deny "write it as \`git push|pull|fetch ...\` with nothing before the subcommand (no \`git -c\`, \`git -C\`, env assignments or paths to git); cd into the project repository first."
fi
sub=${words[1]}

# 2. The project's own repository, its git dir not redirected.
[[ -n $project ]] || deny "no project directory is known, so git $sub can't be checked. $ask_user"
if [[ -f $state/git-dir ]]; then
	project_git=$(<"$state/git-dir")
else
	project_git=$(project_git_dir) || project_git=""
fi
if [[ -z $project_git || ! -d $project_git || -L $project_git || ${project_git##*/} != .git ]]; then
	deny "the project's git dir (${project_git:-none}) isn't a plain .git directory (no repository, a linked worktree, or a symlink), so git $sub can't be checked. $ask_user"
fi
if [[ -e $project_git/commondir ]]; then
	deny "$project_git/commondir exists: it points git at another config and hooks, which may come from the sandbox. Tell the user; don't remove it yourself."
fi
common=$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || common=""
common=$(realpath -e -- "$common" 2>/dev/null) || common=""
if [[ $common != "$project_git" ]]; then
	deny "git $sub runs outside the sandbox, so it's only allowed in the project repository ($project). This directory uses ${common:-no repository}, whose hooks and config the sandbox may have written. $ask_user"
fi
# Config git reads besides .git/config, in files the sandbox may write:
# per-worktree config (extensions.worktreeConfig) and included files.
if [[ $(git -C "$cwd" config --type=bool --get extensions.worktreeConfig 2>/dev/null) == true ]]; then
	deny "extensions.worktreeConfig is on, so git also reads config.worktree files, which the sandbox can write. $ask_user"
fi
if git -C "$cwd" config --local --name-only --get-regexp '^includeif\.|^include\.' >/dev/null 2>&1; then
	deny "the repository's config includes other files, which the sandbox may be able to write. $ask_user"
fi
# Remotes git still reads from files: .git/remotes/NAME and .git/branches/NAME.
if [[ -n $(find "$project_git/remotes" "$project_git/branches" -mindepth 1 -print -quit 2>/dev/null) ]]; then
	deny "$project_git/remotes or $project_git/branches holds files: old-style remotes that the config doesn't show. $ask_user"
fi

# 3. Options from an allowlist; 4. a configured remote, then refspecs.
common_ok='-q|--quiet|-v|--verbose|--dry-run'
case $sub in
fetch) ok="$common_ok|--all|-p|--prune|-P|--prune-tags|-t|--tags|--no-tags|-f|--force|--atomic|--unshallow|--refetch|--no-write-fetch-head|--no-recurse-submodules|--depth=[0-9]+|--deepen=[0-9]+|--filter=(blob:none|tree:0|blob:limit=[0-9]+[kmg]?)" ;;
pull) ok="$common_ok|-r|--rebase|--rebase=(true|false|merges)|--no-rebase|--ff|--no-ff|--ff-only|--autostash|--no-autostash|--no-edit|--squash|--no-commit|--stat|--no-stat|-n|-p|--prune|-t|--tags|--no-tags|--unshallow|--no-recurse-submodules|--depth=[0-9]+" ;;
push) ok="$common_ok|-n|-u|--set-upstream|-f|--force|--force-with-lease|--force-with-lease=[A-Za-z0-9._/@^:-]+|--force-if-includes|--tags|--follow-tags|-d|--delete|--atomic|--porcelain|--no-recurse-submodules|--push-option=[A-Za-z0-9._=:/-]+" ;;
esac
remote="" no_recurse=false
for word in "${words[@]:2}"; do
	if [[ $word == -* ]]; then
		[[ $word != --no-verify ]] ||
			deny "--no-verify skips the hooks that check for leaks and unsigned commits. Run git $sub without it; if a hook blocks it, fix what it reports or show it to the user, who decides whether to bypass it."
		[[ $word =~ ^($ok)$ ]] || deny "\`$word\` isn't allowed in git $sub here (allowed: ${ok//|/ }). Options that take a separate value need the --opt=value form."
		[[ $word != --no-recurse-submodules ]] || no_recurse=true
	elif [[ -z $remote ]]; then
		remote=$word
		if [[ ! $remote =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] ||
			! git -C "$cwd" config --get "remote.$remote.url" >/dev/null 2>&1; then
			deny "\`$remote\` isn't a remote configured in this repository; git $sub may only name one (not a path or URL). $ask_user"
		fi
	elif [[ ! $word =~ ^\+?[A-Za-z0-9._/@^:-]+$ ]]; then
		deny "\`$word\` doesn't look like a refspec."
	fi
done

# The remotes it may use (the one named, or else any) must be network URLs.
# A local path runs upload-pack or receive-pack in that repository, outside
# the sandbox, with that repository's hooks.
network_url() {
	if [[ $1 == *://* ]]; then
		[[ $1 =~ ^(https?|ssh|git|git\+ssh|ssh\+git)://[^/] ]]
	else
		# scp-like [user@]host:path, not a remote helper (helper::address)
		[[ $1 =~ ^([A-Za-z0-9._-]+@)?[A-Za-z0-9][A-Za-z0-9.-]*:([^:]|$) ]]
	fi
}
if [[ -n $remote ]]; then
	keys="^remote\.${remote//./\\.}\.(url|pushurl)$"
else
	keys='^remote\..*\.(url|pushurl)$'
fi
while read -r key url; do
	network_url "$url" ||
		deny "$key is $url, not a network URL: git $sub would run git in that repository outside the sandbox, with its hooks. $ask_user"
done < <(git -C "$cwd" config --get-regexp "$keys" 2>/dev/null || true)

# 5. No submodule recursion.
if [[ $sub != push && $no_recurse != true ]]; then
	deny "add --no-recurse-submodules: git $sub would otherwise run git in submodule git dirs, which the sandbox can write. Run: ${cmd/git $sub/git $sub --no-recurse-submodules}"
fi
exit 0
