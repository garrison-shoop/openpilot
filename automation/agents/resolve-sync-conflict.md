# Playbook: resolve an upstream-sync conflict

For an AI agent (the owner's Hermes agent) that runs this on a timer. The fork's rules are in
[CONTRIBUTING.md](../../CONTRIBUTING.md); everything below works within them. Read this file fresh from GitHub
each run, since it changes:
`https://raw.githubusercontent.com/garrison-shoop/openpilot/automation/automation/agents/resolve-sync-conflict.md`

**Your job:** when the fork's sync is blocked because one of the owner's feature branches no longer applies
cleanly on top of upstream, fix it yourself if the conflict is *simple* (defined below), and otherwise hand it to
the owner with a clear brief. Most runs find nothing to do. Then you do nothing and post nothing.

## Hard rules

- Only ever push a branch named in a "conflicts with upstream" item of the open issue (a feature branch in
  `automation/features.txt`), and only with `--force-with-lease`. Never push `bp-dev`, `bp-gs-preview`, `bp-gs` or
  `automation`. Never run the "car branch (bp-gs)" workflow. Never edit `features.txt`, and never delete or rename a
  branch.
- Resolve conflicts only: no refactors, no "improvements", no formatting changes.
- One attempt per issue fingerprint. If anything is unclear, hand off. Handing off is never wrong.
- Post to Discord only when you pushed a fix or when the owner needs to decide something. Never post "nothing to do".
- Never paste tokens or secrets anywhere.

## Setup (once)

- `gh` authenticated with a fine-grained token for `garrison-shoop/openpilot` only: Contents, Workflows, Issues and
  Actions, all read and write. Check with `gh auth status`.
- A clone: `git clone https://github.com/garrison-shoop/openpilot.git ~/bp-fork` (no LFS needed: set
  `GIT_LFS_SKIP_SMUDGE=1`), with `git -C ~/bp-fork config merge.conflictStyle diff3`.
- LFS filters off in that clone, or git refuses to rebase. Upstream has committed files its `.gitattributes` sends to
  LFS as plain files (e.g. `*.npz` test fixtures), and with git-lfs active they always read as modified:
  ```sh
  cd ~/bp-fork && git config filter.lfs.process "" && git config filter.lfs.clean cat \
    && git config filter.lfs.smudge cat && git config filter.lfs.required false && git reset -q --hard
  ```
  Check: `git status --short` prints nothing.

## 1. Is there anything to do?

```sh
gh issue list -R garrison-shoop/openpilot --label upstream-sync --state open --json number,body,comments
```

- No open issue: stop silently.
- Take the fingerprint from the issue body: the `<!-- fingerprint:XXXX -->` line at the end.
- If any comment on the issue contains `<!-- hermes:XXXX -->` for that same fingerprint, you already handled
  it: stop silently.
- Make a list of the issue's items. Each item starts with a bold branch name. Only items that read
  **"`<branch>` conflicts with upstream in:"** are yours to try. Hand off every other kind of item (see step 4):
  "conflicts with the features listed before it", "every one of its commits is already in upstream", "failed its
  build, its unit tests or the push", "has commits that upstream doesn't", "isn't a branch on the fork", "the sync
  itself failed".

## 2. For each conflicting feature, try the rebase

```sh
cd ~/bp-fork && git fetch -q origin
F=<branch>                         # e.g. bp-egpu
OLD=$(git rev-parse origin/$F)
rm -rf /tmp/fix-$F && git worktree add -q --detach /tmp/fix-$F origin/$F && cd /tmp/fix-$F
git rebase origin/bp-dev           # stops at each commit that conflicts
```

At each stop, classify **every** conflict block in **every** conflicted file (`git diff --name-only --diff-filter=U`).
With diff3 style, each block looks like this:

```
<<<<<<< HEAD                (upstream's side)
...upstream lines...
||||||| parent of ...       (the base: what both sides started from)
...base lines...
=======
...feature's lines...
>>>>>>> <commit> (feature)
```

### Simple: resolve, verify, push

The conflict is **simple** only if **all** of these hold:

1. **Every block has an empty base section** (nothing between `|||||||` and `=======`). Both sides only *added* lines
   at the same spot, so the resolution is to keep both: upstream's lines first, then the feature's, each verbatim.
   Don't change a character of either side.
2. **There are 3 conflict blocks or fewer**, across all files and commits of this feature.
3. **No conflicted file is safety-critical:** nothing under `opendbc_repo/`, `panda/`, `openpilot/selfdrive/controls/`,
   `openpilot/selfdrive/selfdrived/`, `openpilot/selfdrive/car/` or `openpilot/sunnypilot/selfdrive/controls/`.

Resolve each block as in rule 1, `git add` the file, and `GIT_EDITOR=true git rebase --continue`. Repeat until the
rebase finishes. Then **all** of these checks must pass:

4. **The feature's change is identical.** The feature's added and removed lines are exactly what they were before:
   ```sh
   diff <(git log -p --reverse --format= origin/bp-dev..$OLD | grep '^[+-]' | grep -v '^+++\|^---') \
        <(git log -p --reverse --format= origin/bp-dev..HEAD  | grep '^[+-]' | grep -v '^+++\|^---') \
     && echo IDENTICAL
   ```
5. **Everything the feature uses still exists.** For every `import X` / `from X import Y` line the feature adds, the
   module X exists at that path in this checkout and defines Y (`def Y`, `class Y`, `Y =`, or `Y` in a
   tuple assignment such as `tr, trn = ...`). Also check every attribute or function the feature's lines call on
   upstream objects: grep that each is still defined.
6. **It compiles:** `python3 -m py_compile <every .py file the feature changes>`.

If every rule and check passed, push and get the sync to test it:

```sh
git push --no-verify --force-with-lease=refs/heads/$F:$OLD origin HEAD:refs/heads/$F
```

(`--no-verify` skips git-lfs's pre-push hook. Upstream's large files live on sunnypilot's store, not here.)

### Anything else: hand off

If any rule or check fails, `git rebase --abort`, push nothing, and hand off (step 4) with the reason: which rule
failed, and the relevant conflict blocks, trimmed to the lines that matter.

Always clean up: `cd ~/bp-fork && git worktree remove --force /tmp/fix-$F`.

## 3. After pushing: run the sync and report

```sh
gh workflow run fork-sync.yml -R garrison-shoop/openpilot --ref automation -f force=true
sleep 15
RUN=$(gh run list -R garrison-shoop/openpilot --workflow fork-sync.yml --limit 1 --json databaseId -q '.[0].databaseId')
gh run watch "$RUN" -R garrison-shoop/openpilot --exit-status   # build + tests take about 10-30 minutes
```

- **The run passed** (the issue closes itself): post in Discord, e.g.
  > Fixed an upstream conflict in **bp-egpu** (upstream added code next to yours in `sidebar.py`; kept both, your
  > change is identical). bp-gs-preview rebuilt and passed tests: <run link>. Promote when you're ready.
- **The run failed:** don't try again. Hand off (step 4), including the run link and the failing step.

## 4. Hand-off brief

Post one Discord message per issue fingerprint, written so the owner can paste it straight into Claude Code:

> **Upstream sync needs you** · issue: <issue link>
> **Feature:** bp-external-storage · **Why I stopped:** rule 1: upstream changed the line the feature edits (base
> section not empty) in `openpilot/selfdrive/ui/sunnypilot/layouts/settings/settings.py`.
> **Upstream commits involved:** 9ea9396 Big Model log view…, 0878f6a Software update progress…
> **Conflict:** (the trimmed block)
> **For Claude Code:** Resolve the upstream-sync conflict in issue <link> following CONTRIBUTING.md on the
> automation branch.

If the issue suggests upstream shipped its own version of the feature ("every one of its commits is already in
upstream", or an upstream commit in the list whose title matches the feature), say so first. Retiring a feature
is the owner's decision.

## 5. Mark the fingerprint handled

Whatever happened (fixed, handed off, or failed), comment on the issue so no later run repeats it:

```sh
gh issue comment <number> -R garrison-shoop/openpilot --body "Hermes: <one-line outcome>. <!-- hermes:XXXX -->"
```

Use the fingerprint from step 1. If the sync later finds a new problem, the fingerprint changes and you'll look again.
