---
name: pr-handoff
description: Check an open pull request, watch its CI, and hand over the update, merge and cleanup commands.
argument-hint: "[PR number]"
disable-model-invocation: true
---

Take the pull request from open to merged and cleaned up. Without a number,
use the current branch's PR (`gh pr view`). The user pushes, merges and runs
everything marked with `!`; give those commands ready to paste, one per line.
Run each `gh` command on its own, as the sandbox rules in CLAUDE.md say.

BASE is the PR's `baseRefName`, BRANCH its `headRefName`.

## 1. Check the PR

- `gh pr view N --json title,body,state,baseRefName,headRefName,headRefOid,mergeable,mergeStateStatus,files,commits`
- The files and commits are the ones meant to be in it, and `headRefOid` is
  the local branch's tip.
- The user's own commits on the branch have a good signature (`G` in
  `git log --no-merges --format='%G? %h %s' origin/BASE..HEAD`). Commits
  GitHub made and signed, such as the merge from `gh pr update-branch`, show
  `E` here and are fine.
- The body matches the final diff. Changes made after it was written are
  the usual reason it doesn't.

`mergeStateStatus`:

- `BLOCKED`: normal while required checks run; otherwise find out what is
  missing.
- `BEHIND`: give `! gh pr update-branch N`. That adds a merge commit and
  restarts CI, so do it before waiting. Pull the branch before committing
  to it again.
- `DIRTY`: conflicts. Say which files, and offer to rebase.

## 2. Watch CI

- List the runs for `headRefOid` with `gh run list --branch BRANCH --json
  databaseId,workflowName,status,conclusion,headSha`. They can take half a
  minute to appear. A cancelled run for an older commit isn't a failure.
- `gh pr checks N --watch --interval 30` in the background covers all of
  them. Then end the turn.
- On failure, read `gh run view ID --log-failed`, fix it on the branch, run
  the project's check and commit. The branch is already published, so sign
  only what is new; `origin/BASE` would rewrite the commits on the PR:

  ```
  ! git resign origin/BRANCH
  ! git push origin BRANCH
  ```

- On success, confirm `mergeStateStatus` is `CLEAN` before saying it is ready.

## 3. After the merge

Confirm with `gh pr view N --json state,headRefOid` that it is `MERGED` and
that the local branch has no commits beyond `headRefOid`. If it has, say so
and leave the branch alone. Then give:

```
! git switch BASE
! git pull --no-recurse-submodules
! git branch -D BRANCH
```

If `git status` shows changes to a file the merge also touched, the switch
can refuse, or the pull can stash them and end in conflicts: say so first and
ask what to do with them. Add whatever step the repository needs to take
effect (`! nh home switch` for nix-config), and what to check afterwards.
Finish with what is still open from the task.
