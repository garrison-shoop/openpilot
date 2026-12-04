#!/usr/bin/env bash
# Keeps one open issue (label upstream-sync) describing what blocks the sync, and closes it once a run is
# clean. Fails the run only when the problem is new, so a conflict that waits on you emails once, not every
# two hours. Needs GH_TOKEN (issues: write), REPO, RUN_URL, STATE_DIR; BUILD_OUTCOME and CANDIDATE_SHA optional.
set -euo pipefail

LABEL=upstream-sync
TITLE="Upstream sync needs attention"
body=$(cat "$STATE_DIR/problems.md" 2>/dev/null || true)
if [ "${BUILD_OUTCOME:-skipped}" = failure ]; then
  body+="**bp-gs-preview** candidate ${CANDIDATE_SHA:0:10} failed its build, its unit tests or the push, so nothing but the mirror branches was pushed. The log is in the run linked below."$'\n'
fi
if [ "${SETUP_OUTCOME:-success}" = failure ]; then
  body+="The sync itself failed before it could check the branches; see the run linked below."$'\n'
fi

issue=$(gh issue list -R "$REPO" --label "$LABEL" --state open --json number -q '.[0].number' 2>/dev/null || true)

if [ -z "${body//[[:space:]]/}" ]; then
  if [ -n "$issue" ]; then
    gh issue close "$issue" -R "$REPO" --comment "The sync is clean again: $RUN_URL"
  fi
  echo "clean"
  exit 0
fi

fp=$(printf '%s' "$body" | shasum -a 256 | cut -c1-16)
full="$body"$'\n'"Run: $RUN_URL"$'\n\n'"<!-- fingerprint:$fp -->"
echo "$body"

gh label create "$LABEL" -R "$REPO" --color D93F0B --description "Opened by the upstream sync workflow" --force >/dev/null
if [ -z "$issue" ]; then
  gh issue create -R "$REPO" --title "$TITLE" --label "$LABEL" --body "$full"
  exit 1
fi
if gh issue view "$issue" -R "$REPO" --json body -q .body | grep -q "fingerprint:$fp"; then
  echo "already reported in #$issue"
  exit 0
fi
gh issue edit "$issue" -R "$REPO" --body "$full" >/dev/null
gh issue comment "$issue" -R "$REPO" --body "The problem changed; the description is updated. $RUN_URL"
exit 1
