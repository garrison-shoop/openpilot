#!/usr/bin/env bash
# Prints a hash of everything a sync run depends on, so a run whose inputs were already handled can stop early.
#
#   fingerprint.sh remote   the tips on GitHub right now (git ls-remote, a few seconds, no clone)
#   fingerprint.sh run      the tips a finished run left behind, from $STATE_DIR/seen (written by sync.sh): what it
#                           pushed, or what it saw where it pushed nothing. Not a fresh ls-remote, so a branch someone
#                           pushed to during the run still differs, and the next poll picks it up.
#
# Inputs: upstream's tip, each mirror, feature and the candidate; features.txt; and AUTOMATION_SHA (the automation
# branch's commit), so a change to the scripts or the feature list runs again.
set -euo pipefail

: "${UPSTREAM_URL:?}" "${FEATURES_FILE:?}"
UPSTREAM_BRANCH=${UPSTREAM_BRANCH:-bp-dev}
MIRRORS=${MIRRORS:-bp-dev}
CANDIDATE=${CANDIDATE:-bp-gs-preview}

features() { grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$FEATURES_FILE" || true; }

tips() {
  case "$1" in
    remote)
      : "${FORK_URL:?}"
      local heads b
      heads=$(git ls-remote "$FORK_URL" 'refs/heads/*')
      echo "upstream $(git ls-remote "$UPSTREAM_URL" "refs/heads/$UPSTREAM_BRANCH" | cut -f1)"
      for b in $MIRRORS $(features) $CANDIDATE; do
        echo "$b $(awk -v r="refs/heads/$b" '$2 == r {print $1}' <<< "$heads")"
      done
      ;;
    run)
      : "${STATE_DIR:?}"
      # later lines win: publish appends what it pushed after prepare's lines
      awk '{tip[$1] = $2} END {for (b in tip) print b, tip[b]}' "$STATE_DIR/seen" 2>/dev/null || true
      ;;
    *) echo "usage: $0 remote|run" >&2; exit 2 ;;
  esac
}

{
  # an empty tip (no such branch) and "-" mean the same
  tips "$1" | awk '{print $1, ($2 == "" ? "-" : $2)}' | sort
  echo "features.txt $(features | tr '\n' ' ')"
  echo "automation ${AUTOMATION_SHA:-}"
} | tee "${FINGERPRINT_LOG:-/dev/null}" | shasum -a 256 | cut -c1-32
