#!/usr/bin/env bash
# Bring new upstream Horizon commits into horizon/ without losing the port's changes.
#
# horizon/ is a vendored snapshot, not a git fork, so a plain "sync fork" cannot work. This does a real
# three-way merge of the horizon/ folder only:
#     base   = upstream Horizon at the commit recorded in docs/HORIZON_UPSTREAM (what horizon/ was cut from)
#     ours   = horizon/ on main now (upstream + every change of this port)
#     theirs = upstream Horizon's newest commit
# and writes the result to a branch (default: upstream-sync) as two commits:
#     1. "horizon: pristine upstream Horizon <sha>"   the untouched upstream tree (the new baseline)
#     2. "Sync horizon/ with upstream <sha>"          that tree with the port's changes merged back in,
#                                                     docs/HORIZON_BASELINE and both patches regenerated
# Nothing on main changes: merge the branch's pull request with "Create a merge commit" (not squash/rebase)
# so the baseline commit stays in history. Conflicts are committed with markers; fix them, run
# tools/horizon_diff.sh --patch, and push.
#
# Env: UPSTREAM_URL, UPSTREAM_REF (default main), SYNC_BRANCH (default upstream-sync),
#      DRY_RUN=1 (build the branch locally, do not push).
set -euo pipefail
cd "$(dirname "$0")/.."

UP_URL=${UPSTREAM_URL:-https://github.com/horizon-rust/horizon.git}
UP_REF=${UPSTREAM_REF:-main}
BRANCH=${SYNC_BRANCH:-upstream-sync}
STATE=docs/HORIZON_UPSTREAM
out() { [ -n "${GITHUB_OUTPUT:-}" ] && echo "$1=$2" >> "$GITHUB_OUTPUT" || true; }

old=$(tr -d '[:space:]' < "$STATE")
new=$(git ls-remote "$UP_URL" "refs/heads/$UP_REF" | cut -f1)
[ -n "$new" ] || { echo "sync_upstream: cannot read $UP_REF from $UP_URL" >&2; exit 1; }
if [ "$old" = "$new" ]; then echo "Up to date with upstream at $old"; out changed false; exit 0; fi
git diff --quiet && git diff --cached --quiet || { echo "sync_upstream: working tree is not clean" >&2; exit 1; }
start=$(git rev-parse HEAD)

echo "Fetching upstream $new (and base $old)"
git fetch -q --depth=1 "$UP_URL" "$new"; new_tree=$(git rev-parse 'FETCH_HEAD^{tree}')
if git fetch -q --depth=1 "$UP_URL" "$old" 2>/dev/null; then
  old_tree=$(git rev-parse 'FETCH_HEAD^{tree}')
else  # old commit gone upstream (force push): fall back to the recorded pristine baseline commit
  old_tree=$(git rev-parse "$(tr -d '[:space:]' < docs/HORIZON_BASELINE):horizon")
fi
ours_tree=$(git rev-parse "$start:horizon")

mk() { git commit-tree "$1" -m "$2"; }   # root commits so merge-tree can take explicit trees
set +e
res=$(git merge-tree --write-tree --name-only --merge-base="$(mk "$old_tree" base)" "$(mk "$ours_tree" ours)" "$(mk "$new_tree" theirs)")
rc=$?
set -e
[ "$rc" -le 1 ] || { echo "sync_upstream: merge-tree failed ($rc)" >&2; echo "$res" >&2; exit 1; }
merged_tree=$(echo "$res" | sed -n 1p)
conflicts=$(echo "$res" | sed -n '2,/^$/p' | sed -e '/^$/d' -e 's#^#horizon/#')

git checkout -q -B "$BRANCH" "$start"
git rm -rqf horizon
git read-tree --prefix=horizon/ -u "$new_tree"
git commit -q -m "horizon: pristine upstream Horizon $new (baseline for tools/horizon_diff.sh)"
baseline=$(git rev-parse HEAD)

git rm -rqf horizon
git read-tree --prefix=horizon/ -u "$merged_tree"
echo "$new" > "$STATE"
git add -A horizon "$STATE"
git commit -q -m "Sync horizon/ with upstream $new" -m "From $old. Compare: ${UP_URL%.git}/compare/$old...$new${conflicts:+

Conflicts left in the files (markers committed):
$conflicts}"
echo "$baseline" > docs/HORIZON_BASELINE
bash tools/horizon_diff.sh --patch
git add docs
git commit -q --amend --no-edit

{
  echo "New upstream commits for \`horizon/\`: [\`${old:0:10}...${new:0:10}\`](${UP_URL%.git}/compare/$old...$new)."
  echo
  echo "The port's changes were three-way merged onto the new upstream; nothing reaches \`main\` until you merge this."
  if [ -n "$conflicts" ]; then
    echo; echo "**Conflicts (markers are committed, fix them before merging):**"; echo '```'; echo "$conflicts"; echo '```'
    echo "After fixing: \`tools/horizon_diff.sh --patch\`, commit, push."
  fi
  echo; echo "Before merging: run **ios-build** on this branch (Actions tab). A clean merge can still fail to compile."
  echo "Merge with **Create a merge commit** (not squash/rebase) so the new baseline commit stays in history."
} > "${SYNC_PR_BODY:-/tmp/sync_pr_body.md}"

if [ -z "${DRY_RUN:-}" ]; then git push -q --force origin "$BRANCH"; fi
out changed true
out conflicts "$([ -n "$conflicts" ] && echo true || echo false)"
if [ -n "$conflicts" ]; then echo "Branch $BRANCH ready with conflicts in $(echo "$conflicts" | wc -l | tr -d ' ') file(s):"; echo "$conflicts"; else echo "Branch $BRANCH ready: clean merge"; fi
