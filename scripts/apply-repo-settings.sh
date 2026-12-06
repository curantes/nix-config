#!/usr/bin/env bash
# Apply this repo's GitHub settings: merge methods, Actions permissions,
# Dependabot, secret scanning and the rulesets in .github/rulesets/.
# Safe to re-run; it puts the repo back in the declared state after a
# change made by hand in the web UI.
#
# Usage: scripts/apply-repo-settings.sh [owner/repo]   (needs gh with admin rights)
set -euo pipefail

cd "$(dirname "$0")/.."
repo=${1:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}
visibility=$(gh api "repos/$repo" --jq .visibility)
echo "Applying settings to $repo ($visibility)"

# Squash merges only: one commit per PR, which GitHub signs, so main stays
# linear and passes required_signatures (a rebase merge rewrites commits
# and drops their signatures). The PR title is the Conventional Commit
# summary; the branch's commit messages, trailers included, are the body.
# Merged branches are deleted. No auto-merge: Renovate PRs are reviewed
# (nixos-unstable can build fine and still change behaviour).
gh api -X PATCH "repos/$repo" --silent --input - <<'EOF'
{
  "allow_merge_commit": false,
  "allow_squash_merge": true,
  "allow_rebase_merge": false,
  "squash_merge_commit_title": "PR_TITLE",
  "squash_merge_commit_message": "COMMIT_MESSAGES",
  "allow_auto_merge": false,
  "delete_branch_on_merge": true,
  "has_projects": false,
  "has_wiki": false
}
EOF

# Workflows get a read-only token and can't approve PRs; every action must be
# pinned to a full commit SHA (Renovate keeps the pins current).
gh api -X PUT "repos/$repo/actions/permissions" --silent --input - <<'EOF'
{ "enabled": true, "allowed_actions": "all", "sha_pinning_required": true }
EOF
gh api -X PUT "repos/$repo/actions/permissions/workflow" --silent --input - <<'EOF'
{ "default_workflow_permissions": "read", "can_approve_pull_request_reviews": false }
EOF

# Renovate opens the dependency PRs, including security ones, and reads
# Dependabot alerts to do it: alerts on, Dependabot's own update PRs off.
gh api -X PUT "repos/$repo/vulnerability-alerts" --silent
gh api -X DELETE "repos/$repo/automated-security-fixes" --silent

# Secret scanning and push protection are free on public repos only.
if [[ $visibility == public ]]; then
	gh api -X PATCH "repos/$repo" --silent --input - <<'EOF'
{
  "security_and_analysis": {
    "secret_scanning": { "status": "enabled" },
    "secret_scanning_push_protection": { "status": "enabled" }
  }
}
EOF
else
	echo "Skipped secret scanning: needs a public repo (or GitHub Advanced Security)."
fi

# Rulesets are matched by name: update the existing one, or create it.
apply_ruleset() {
	local file=$1 name existing
	name=$(jq -r .name "$file")
	existing=$(gh api "repos/$repo/rulesets" --jq ".[] | select(.name == \"$name\") | .id") || return 1
	if [[ -n $existing ]]; then
		gh api -X PUT "repos/$repo/rulesets/$existing" --silent --input "$file" || return 1
		echo "Updated ruleset '$name' ($existing)"
	else
		gh api -X POST "repos/$repo/rulesets" --silent --input "$file" || return 1
		echo "Created ruleset '$name'"
	fi
}

# On a private repo rulesets need a paid plan: report that and keep the
# settings above, instead of failing the whole run.
for file in .github/rulesets/*.json; do
	apply_ruleset "$file" && continue
	[[ $visibility == public ]] && exit 1
	echo "Ruleset $file not applied: on a private repo rulesets need GitHub Pro or Team." >&2
	echo "Re-run this script once the repo is public." >&2
done
