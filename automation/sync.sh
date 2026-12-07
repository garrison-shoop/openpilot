#!/usr/bin/env bash
# Upstream sync for this fork. Runs inside a full clone whose `origin` is the fork.
#
#   sync.sh prepare   fetch upstream; fast-forward the mirror branches (pushed right away, they are upstream
#                     verbatim); rebase each feature branch onto upstream; build the candidate (upstream + all
#                     features). Nothing else is pushed yet. Sets test_needed / candidate / blocked outputs.
#   sync.sh publish   push the rebased features and the candidate, after the candidate's build and tests pass.
#
# Pushes use --force-with-lease against the tips seen in `prepare`, so a branch someone pushed to in the
# meantime is never overwritten. Problems go to $STATE_DIR/problems.md for report.sh.
set -euo pipefail

: "${UPSTREAM_URL:?}" "${FEATURES_FILE:?}" "${STATE_DIR:?}"
UPSTREAM_BRANCH=${UPSTREAM_BRANCH:-bp-dev}
MIRRORS=${MIRRORS:-bp-dev}
CANDIDATE=${CANDIDATE:-bp-gs-preview}
DRY_RUN=${DRY_RUN:-0}

mkdir -p "$STATE_DIR"
PROBLEMS=$STATE_DIR/problems.md

out() { echo "$1=$2"; if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "$1=$2" >> "$GITHUB_OUTPUT"; fi; }
problem() { printf '%s\n\n' "$*" >> "$PROBLEMS"; printf 'PROBLEM: %s\n' "$*" >&2; }
# $STATE_DIR/seen: the tip each branch ends the run at, for fingerprint.sh (later lines win)
seen() { echo "$1 ${2:--}" >> "$STATE_DIR/seen"; }
# --no-verify: skip git-lfs's pre-push hook. Upstream's LFS objects live on sunnypilot's Hugging Face store (.lfsconfig),
# where devices fetch them from; this fork pushes only the commits, and has no login there to upload to.
push() { if [ "$DRY_RUN" = 1 ]; then echo "dry run, skipped: git push --no-verify $*"; else git push --no-verify "$@"; fi; }
features() { grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$FEATURES_FILE" || true; }
remote_sha() { git rev-parse -q --verify "refs/remotes/origin/$1^{commit}" || true; }
conflicted() { git diff --name-only --diff-filter=U; }

conflict_report() {  # feature base upstream files...
  local f=$1 base=$2 up=$3; shift 3
  echo "**$f** conflicts with upstream in:"
  printf -- '- `%s`\n' "$@"
  echo
  echo "Upstream commits that touched those files since $f was last rebased:"
  echo
  git log --format='- %h %s' "$base..$up" -- "$@"
  echo
  echo "If one of them is upstream's own version of this feature, delete $f from automation/features.txt" \
       "(on the automation branch). Otherwise rebase $f onto $UPSTREAM_BRANCH by hand and push it; the next run" \
       "picks it up."
}

prepare() {
  : > "$PROBLEMS"
  : > "$STATE_DIR/features"
  : > "$STATE_DIR/candidate"
  : > "$STATE_DIR/seen"
  # No LFS in this clone: it never needs the large files, and upstream sometimes commits a file its .gitattributes
  # sends to LFS as a plain blob (e.g. the *.npz QR fixtures from openpilot #38814). With git-lfs's filters on, such a
  # file always reads as modified, and git refuses to rebase. Pass-through filters keep every file exactly as
  # committed (LFS pointers stay pointers, as with `lfs: false`).
  git config filter.lfs.process ""
  git config filter.lfs.clean cat
  git config filter.lfs.smudge cat
  git config filter.lfs.required false
  git reset -q --hard
  git config user.name >/dev/null || git config user.name "upstream-sync"
  git config user.email >/dev/null || git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

  git fetch -q --no-tags --prune origin '+refs/heads/*:refs/remotes/origin/*'
  git fetch -q --no-tags "$UPSTREAM_URL" "+refs/heads/$UPSTREAM_BRANCH:refs/remotes/upstream/$UPSTREAM_BRANCH"
  local up
  up=$(git rev-parse "refs/remotes/upstream/$UPSTREAM_BRANCH")
  echo "upstream $UPSTREAM_BRANCH: $(git log -1 --format='%h %s' "$up")"
  seen upstream "$up"
  seen "$CANDIDATE" "$(remote_sha "$CANDIDATE")"

  # 1. mirrors: fast-forward only
  local m cur
  for m in $MIRRORS; do
    cur=$(remote_sha "$m")
    if [ -z "$cur" ]; then
      echo "$m: not on the fork, skipped"
      seen "$m" ""
    elif [ "$cur" = "$up" ]; then
      echo "$m: up to date"
      seen "$m" "$up"
    elif git merge-base --is-ancestor "$cur" "$up"; then
      echo "$m: fast-forward by $(git rev-list --count "$cur..$up") commit(s)"
      push -q origin "--force-with-lease=refs/heads/$m:$cur" "$up:refs/heads/$m"
      seen "$m" "$up"
    else
      seen "$m" "$cur"
      problem "**$m** has $(git rev-list --count "$up..$cur") commit(s) that upstream doesn't, so it wasn't fast-forwarded. Move them to a feature branch, then reset $m to upstream."
    fi
  done

  # 2. features: rebase each onto upstream on its own
  local blocked=0 changed=0 f old base new files
  for f in $(features); do
    old=$(remote_sha "$f")
    seen "$f" "$old"  # until it's pushed
    if [ -z "$old" ]; then
      problem "**$f** is listed in automation/features.txt but isn't a branch on the fork."
      blocked=1
      continue
    fi
    base=$(git merge-base "$old" "$up")
    if [ "$base" = "$old" ]; then
      # no commits of its own (e.g. bp-wip between pieces of work): keep it level with upstream, nothing to test
      if [ "$old" != "$up" ]; then
        echo "$f: no commits of its own, fast-forward"
        push -q origin "--force-with-lease=refs/heads/$f:$old" "$up:refs/heads/$f"
      else
        echo "$f: no commits of its own, up to date"
      fi
      seen "$f" "$up"
      continue
    fi
    if [ "$base" = "$up" ]; then
      new=$old
    else
      git checkout -q --detach "$old"
      if git rebase -q --onto "$up" "$base" > "$STATE_DIR/rebase-$f.log" 2>&1; then
        new=$(git rev-parse HEAD)
      else
        files=$(conflicted)
        sed 's/^/  rebase: /' "$STATE_DIR/rebase-$f.log"
        git status --short | head -20 | sed 's/^/  status: /'
        if git rev-parse -q --verify REBASE_HEAD >/dev/null || [ -d "$(git rev-parse --git-path rebase-merge)" ]; then
          git rebase --abort
        fi
        if [ -n "$files" ]; then
          # shellcheck disable=SC2086
          problem "$(conflict_report "$f" "$base" "$up" $files)"
        else
          # not a conflict: the rebase couldn't start or stopped for another reason (the log says which)
          problem "**$f**: the rebase onto upstream failed without a conflict, so this is a sync problem, not the feature's. git said:"$'\n\n```\n'"$(tail -n 20 "$STATE_DIR/rebase-$f.log")"$'\n```'
        fi
        git reset -q --hard
        blocked=1
        continue
      fi
    fi
    if [ "$new" = "$up" ]; then
      problem "**$f**: every one of its commits is already in upstream, so the rebase dropped them all. It looks upstreamed: delete it from automation/features.txt and retire the branch."
      continue
    fi
    git update-ref "refs/auto/$f" "$new"
    echo "$f $old $new" >> "$STATE_DIR/features"
    if [ "$new" != "$old" ]; then changed=1; fi
    echo "$f: $(git rev-list --count "$up..$new") commit(s), $([ "$new" = "$old" ] && echo unchanged || echo rebased)"
  done

  if [ "$blocked" = 1 ]; then
    echo "blocked: nothing but the mirrors is pushed this run"
    out blocked true
    out test_needed false
    return
  fi

  # 3. candidate: upstream + every feature, in features.txt order
  git checkout -q --detach "$up"
  for f in $(features); do
    git show-ref -q --verify "refs/auto/$f" || continue
    if ! git cherry-pick "$up..refs/auto/$f" > "$STATE_DIR/pick-$f.log" 2>&1; then
      files=$(conflicted)
      git cherry-pick --abort
      problem "**$f** rebases onto upstream cleanly but conflicts with the features listed before it in automation/features.txt, in: $(echo $files). Reorder them, or base $f on the one it needs."
      out blocked true
      out test_needed false
      return
    fi
  done
  local cand cand_old
  cand=$(git rev-parse HEAD)
  cand_old=$(remote_sha "$CANDIDATE")
  out blocked false
  if [ -n "$cand_old" ] && [ "$changed" = 0 ] && git merge-base --is-ancestor "$up" "$cand_old" \
     && git diff --quiet "$cand_old" "$cand"; then
    echo "$CANDIDATE: up to date"
    out test_needed false
    return
  fi
  git update-ref "refs/auto/$CANDIDATE" "$cand"
  echo "$CANDIDATE ${cand_old:--} $cand" > "$STATE_DIR/candidate"  # "-": no such branch yet
  echo "$CANDIDATE: new candidate $(git rev-parse --short "$cand") on upstream $(git rev-parse --short "$up")"
  out candidate "$cand"
  out test_needed true
}

publish() {
  local args=() f old new
  while read -r f old new; do
    if [ "$old" != "$new" ]; then args+=("--force-with-lease=refs/heads/$f:$old" "$new:refs/heads/$f"); fi
  done < "$STATE_DIR/features"
  if [ -s "$STATE_DIR/candidate" ]; then
    read -r f old new < "$STATE_DIR/candidate"
    if [ "$old" = - ]; then old=; fi
    args+=("--force-with-lease=refs/heads/$f:$old" "$new:refs/heads/$f")
  fi
  if [ "${#args[@]}" -eq 0 ]; then
    echo "nothing to push"
    return
  fi
  push --atomic origin "${args[@]}"
  while read -r f old new; do seen "$f" "$new"; done < "$STATE_DIR/features"
  if [ -s "$STATE_DIR/candidate" ]; then read -r f old new < "$STATE_DIR/candidate"; seen "$f" "$new"; fi
}

case "${1:-}" in
  prepare) prepare ;;
  publish) publish ;;
  *) echo "usage: $0 prepare|publish" >&2; exit 2 ;;
esac
