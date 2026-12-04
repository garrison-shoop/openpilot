#!/usr/bin/env bash
# Moves the branch the car runs.
#   car.sh promote   point $CAR_BRANCH at $REF; its old tip is kept as tag car/<UTC time>
#   car.sh rollback  point $CAR_BRANCH back at the newest car/* tag (then deletes that tag, so a second rollback
#                    goes one further back); the tip it leaves is kept as tag car-rejected/<UTC time>
# Needs GH_TOKEN (contents + workflows write) and REPO.
set -euo pipefail

: "${REPO:?}"
CAR_BRANCH=${CAR_BRANCH:-bp-gs}
REF=${REF:-bp-gs-preview}
ts=$(date -u +%Y%m%d-%H%M%S)

say() { echo "$*"; if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then echo "$*" >> "$GITHUB_STEP_SUMMARY"; fi; }
ref_sha() { gh api "repos/$REPO/git/ref/$1" -q .object.sha 2>/dev/null || true; }
set_ref() {  # heads/x|tags/x sha
  if [ -n "$(ref_sha "$1")" ]; then
    gh api -X PATCH "repos/$REPO/git/refs/$1" -f sha="$2" -F force=true >/dev/null
  else
    gh api -X POST "repos/$REPO/git/refs" -f ref="refs/$1" -f sha="$2" >/dev/null
  fi
}
describe() { gh api "repos/$REPO/commits/$1" -q '"\(.sha[0:10]) \(.commit.message | split("\n")[0])"'; }

cur=$(ref_sha "heads/$CAR_BRANCH")
case "${1:-}" in
  promote)
    new=$(gh api "repos/$REPO/commits/$REF" -q .sha)
    if [ "$new" = "$cur" ]; then
      say "$CAR_BRANCH is already at $REF ($(describe "$new"))."
      exit 0
    fi
    if [ -n "$cur" ]; then set_ref "tags/car/$ts" "$cur"; fi
    set_ref "heads/$CAR_BRANCH" "$new"
    say "Promoted **$REF** to **$CAR_BRANCH**: $(describe "$new")"
    if [ -n "$cur" ]; then
      say ""
      say "Previous build kept as tag \`car/$ts\`. Changes: https://github.com/$REPO/compare/$cur...$new"
    fi
    ;;
  rollback)
    prev=$(gh api "repos/$REPO/git/matching-refs/tags/car/" -q '.[].ref' | sort | tail -1)
    if [ -z "$prev" ]; then
      say "No car/* tag to roll back to."
      exit 1
    fi
    prev=${prev#refs/}
    sha=$(ref_sha "$prev")
    if [ -n "$cur" ]; then set_ref "tags/car-rejected/$ts" "$cur"; fi
    set_ref "heads/$CAR_BRANCH" "$sha"
    gh api -X DELETE "repos/$REPO/git/refs/$prev" >/dev/null
    say "Rolled **$CAR_BRANCH** back to \`${prev#tags/}\`: $(describe "$sha")"
    if [ -n "$cur" ]; then say ""; say "The build it replaced is kept as tag \`car-rejected/$ts\`."; fi
    ;;
  *) echo "usage: $0 promote|rollback" >&2; exit 2 ;;
esac
