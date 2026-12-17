#!/usr/bin/env bash
#
# publish.sh — publish what a translation run produced: push the week branch,
# open its PR unless one is open, and post the run report on it.
#
# run-daily.sh calls this at the end of a run. Under I18N_PUBLISH=defer it
# prints the call instead, for whoever holds the GitHub credential: CI makes it
# from a job of its own, which receives the week branch from the translation
# job as a git bundle and the run report as a file.
#
# Usage: hack/i18n/publish.sh <i18n/week-YYYY-WNN> <new|none> [bundle]
#   new     the run committed translations on that branch: push it, open its PR
#           unless one is open, and post the run report there.
#   none    the run committed nothing: post the run report on the week's PR, if
#           one is open.
#   bundle  with new only: a git bundle holding refs/heads/<branch>, as CI's
#           publish job receives it; the branch is fetched from it first.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

usage() {
  echo "usage: hack/i18n/publish.sh <i18n/week-YYYY-WNN> <new|none> [bundle]" >&2
  exit 2
}

BRANCH="${1:-}"
RESULT="${2:-}"
BUNDLE="${3:-}"
# In CI the branch and the result are outputs of the translation job, which ran
# third-party tooling; anything but a week branch would push or comment
# somewhere the pipeline never writes.
[[ "$BRANCH" =~ ^i18n/week-[0-9]{4}-W[0-9]{2}$ ]] || usage
[ "$RESULT" = new ] || [ "$RESULT" = none ] || usage
[ -z "$BUNDLE" ] || [ "$RESULT" = new ] || usage

if ! gh auth status >/dev/null 2>&1; then
  echo "error: gh is not authenticated — run 'gh auth login' or set GH_TOKEN." >&2
  exit 1
fi

FINDINGS="hack/i18n/last-run-findings.md"

# The number of this week's open PR, if there is one. Matched on the head
# repository as well as the branch name: a fork's PR from a branch of the same
# name is not ours to comment on or to stand in for ours.
open_pr() {
  gh pr list --head "$BRANCH" --state open --json number,isCrossRepository \
    --jq '[.[] | select(.isCrossRepository == false)][0].number // empty'
}

if [ "$RESULT" = none ]; then
  # Nothing to publish still isn't nothing to report: the run may have stopped
  # early on the usage limit or skipped pages on error. Post the report to this
  # week's PR when one is already open; on the first run of a week there is no
  # PR yet, and the copy run-daily.sh keeps in its state dir is the record.
  if [ -f "$FINDINGS" ]; then
    PR="$(open_pr 2>/dev/null || true)"
    if [ -n "$PR" ]; then
      { printf '#### Run %s (no new pages published)\n\n' "$(date -u +%Y-%m-%d\ %H:%MZ)"; cat "$FINDINGS"; } \
        | gh pr comment "$PR" --body-file -
    fi
  fi
  exit 0
fi

if [ -n "$BUNDLE" ]; then
  # This one branch and nothing else: no other ref of the clone, tags and
  # remote-tracking refs included, may move. fsck, because the objects come from
  # the translation job.
  git -c fetch.fsckObjects=true fetch --quiet --no-tags "$BUNDLE" \
    "refs/heads/$BRANCH:refs/heads/$BRANCH"
fi

# The PR promises translated pages only, and in CI the commits come from a job
# that ran third-party tooling (the model CLI and its packages), so hold every
# commit the branch has on top of main to that promise before pushing, not
# just the net diff: a commit that a later one undoes is still pushed. Each may
# change only plain files (mode 100644, as every file under content/ is), or
# delete them, under content/<lang>/ for a language other than en, with no path
# component starting with a dot. That leaves out symlinks, submodules,
# executables and files such as .gitattributes. Merges are refused outright, as
# their own diff hides what they bring in; the pipeline never makes one.
# quotePath is off so a non-ASCII page name prints as is; a name git still
# quotes does not start with content/ and is refused.
BASE="$(git merge-base origin/main "refs/heads/$BRANCH")"
MERGES="$(git rev-list --min-parents=2 "$BASE..refs/heads/$BRANCH")"
if [ -n "$MERGES" ]; then
  echo "error: $BRANCH has merge commits on top of main — refusing to push:" >&2
  printf '%s\n' "$MERGES" >&2
  exit 1
fi
OUTSIDE="$(git rev-list "$BASE..refs/heads/$BRANCH" \
           | git -c core.quotePath=false diff-tree --stdin -r --root --no-renames --raw --no-abbrev \
           | awk -F'\t' '!/^:/ { commit = substr($0, 1, 12); next }
                         { split($1, f, " "); mode = f[2]; path = $2
                           if ((mode != "100644" && mode != "000000") ||
                               path !~ /^content\/[^\/]+\// || path ~ /^content\/en\// || path ~ /(^|\/)\./)
                             print commit ": " path " (mode " mode ")" }')"
if [ -n "$OUTSIDE" ]; then
  echo "error: $BRANCH changes more than translated pages under content/<lang>/ — refusing to push:" >&2
  printf '%s\n' "$OUTSIDE" >&2
  exit 1
fi

git push --quiet -u origin "refs/heads/$BRANCH:refs/heads/$BRANCH"

PR_BODY="Automated translation run. Touches \`content/<lang>/\` only — no changes to code, layouts, config, or the English source.

This PR collects **this week's** translations; the pipeline runs daily and pushes onto this branch, so please review and merge it at the end of the week.

Each page went through the machine review gate: translation, a back-translation meaning check, and two virtual reviewers prompted as native speakers (technical editor + Cozystack maintainer). Pages that cleared it are stamped \`translation_review: auto-reviewed\`; pages where findings stayed open are stamped \`auto-reviewed-with-findings\` — review those first. The reviewers are the same model as the translator, so this gate measures self-consistency, not human ratification.

Every localized page carries a machine-translation banner linking to the English original until a native speaker sets \`translation_review: ratified\`."

# Open a PR only if this week's branch has no open one. A merged or closed PR
# must not count, or the week's later work would sit on an orphan branch.
PR="$(open_pr 2>/dev/null || true)"
if [ -z "$PR" ]; then
  # No `|| true` here (or on the comment below): commits are already pushed, so a
  # failed `gh` call must fail the run — a cron exit 0 with pushed commits and no
  # PR would be indistinguishable from a good run.
  PR="$(gh pr create --base main --head "$BRANCH" \
    --title "i18n: translation update, week $(date -u +%G-W%V)" \
    --body "$PR_BODY")"
fi

# Surface what the reviewers actually found. A "-with-findings" stamp with no
# record of the finding is not something a maintainer can act on.
#
# This goes in a COMMENT, not the PR body: the body would have to be rewritten
# every day, and each rewrite would drop the previous days' findings — the PR
# accumulates a week of runs, but the report file only ever holds the last one.
# Comments accumulate on their own, so the thread ends up being the week's log.
if [ -f "$FINDINGS" ]; then
  { printf '#### Run %s\n\n' "$(date -u +%Y-%m-%d\ %H:%MZ)"; cat "$FINDINGS"; } \
    | gh pr comment "$PR" --body-file -
fi

# There is deliberately no auto-merge code path: "nothing reaches the production
# site without a maintainer merging it" is a property of this script, not a
# default that one config word away stops being true.
echo "PR left open for a maintainer to review and merge (weekly)."
