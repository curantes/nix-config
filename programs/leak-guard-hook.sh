#!/usr/bin/env bash
# Global git hook dispatcher, installed by programs/leak-guard.nix as every
# hook name in core.hooksPath. It
#   1. runs gitleaks with a private denylist in repos that enable
#      leakguard.enabled (set by an includeIf on the remote URL), and
#   2. then runs the repository's own .git/hooks/<name>, which a global
#      core.hooksPath would otherwise silently disable.
#
# The denylist (gitleaks TOML) lives outside every repo, so the patterns it
# protects are never published themselves.
set -euo pipefail

hook=$(basename "$0")
gitleaks=@gitleaks@
denylist=${LEAKGUARD_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/git/leak-denylist.toml}
input=""
[[ $hook == pre-push ]] && input=$(cat)

# Every scan ends in "|| return 1": guard runs under "if !", where bash
# ignores set -e inside the function.
guard() {
	[[ $(git config --type=bool leakguard.enabled 2>/dev/null || echo false) == true ]] || return 0
	case $hook in pre-commit | commit-msg | pre-push) ;; *) return 0 ;; esac
	if [[ ! -r $denylist ]]; then
		echo "leak-guard: $denylist is missing." >&2
		echo "Create it, or run 'git config leakguard.enabled false' in this repo." >&2
		return 1
	fi
	local args=(--redact --no-banner --log-level warn --config "$denylist")
	case $hook in
	pre-commit) "$gitleaks" git --pre-commit --staged "${args[@]}" || return 1 ;;
	commit-msg) "$gitleaks" stdin "${args[@]}" <"$1" || return 1 ;;
	pre-push)
		local zero lsha rsha range
		zero=$(printf '0%.0s' {1..40})
		[[ $(git rev-parse --show-object-format) == sha256 ]] && zero+=$(printf '0%.0s' {1..24})
		while read -r _ lsha _ rsha; do
			[[ -z $lsha || $lsha == "$zero" ]] && continue # ref deletion
			if [[ $rsha != "$zero" ]] && git cat-file -e "$rsha^{commit}" 2>/dev/null; then
				range="$rsha..$lsha"
			else
				range="$lsha --not --remotes=$1" # new branch or unknown remote tip
			fi
			"$gitleaks" git --log-opts="$range" "${args[@]}" || return 1
			# shellcheck disable=SC2086 # $range holds several git log arguments
			git log --format=%B $range | "$gitleaks" stdin "${args[@]}" || return 1
		done <<<"$input"
		;;
	esac
}

if ! guard "$@"; then
	echo "leak-guard: $hook blocked. Fix the finding (or bypass with --no-verify if it is a false positive)." >&2
	exit 1
fi

local_hook="$(git rev-parse --git-common-dir)/hooks/$hook"
[[ -x $local_hook ]] || exit 0
if [[ $hook == pre-push ]]; then
	exec "$local_hook" "$@" <<<"$input"
fi
exec "$local_hook" "$@"
