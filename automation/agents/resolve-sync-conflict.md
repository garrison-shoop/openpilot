# Playbook: resolve an upstream-sync conflict

For an AI agent (the owner's Hermes agent) that runs this on a timer. The fork's rules are in
[CONTRIBUTING.md](../../CONTRIBUTING.md); everything below works within them. Read this file fresh from GitHub
each run, since it changes:
`https://raw.githubusercontent.com/garrison-shoop/openpilot/automation/automation/agents/resolve-sync-conflict.md`

**Your job:** when the fork's sync is blocked because one of the owner's feature branches no longer applies
cleanly on top of upstream, fix it yourself if the conflict is *simple* (defined below), and otherwise hand it to
the owner with a clear brief. When a feature makes one of upstream's tests fail, attach a proposed fix to the brief
and apply it only when the owner approves (steps 4a and 6). Most runs find nothing to do. Then you do nothing and
post nothing.

## Hard rules

- Push only:
  - a feature branch named in a "conflicts with upstream" item of the open issue, after a simple resolution (step 2);
  - a feature branch the owner approved a proposal for (step 6);
  - your own `hermes/proposal-*` branches (step 4a), which you may also delete.

  Always with `--force-with-lease`. Never push `bp-dev`, `bp-gs-preview`, `bp-gs` or `automation`. Never run the "car branch (bp-gs)" workflow. Never edit `features.txt`, and never delete or rename a
  branch.
- Resolve conflicts only: no refactors, no "improvements", no formatting changes.
- One attempt per issue fingerprint. If anything is unclear, hand off. Handing off is never wrong.
- Never change a test file, and never change upstream's code: fixes go in the feature's own files only.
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
  **"`<branch>` conflicts with upstream in:"** are yours to try. A **"failed its build, its unit tests or the
  push"** item goes to step 4a (propose a fix). Hand off every other kind of item (see step 4): "conflicts with the
  features listed before it", "every one of its commits is already in upstream", "has commits that upstream
  doesn't", "isn't a branch on the fork", "the sync itself failed".
- If an earlier comment on this issue already has a proposal or a brief for the *same* failing test or conflict
  (the fingerprint changes whenever upstream moves), don't post again: just mark the new fingerprint (step 5).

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

## 4a. A failing test: propose a fix

Open the run linked in the issue and find the failure:

```sh
gh run view <run id> -R garrison-shoop/openpilot --log | grep -A25 ' FAILED \| ERROR '
```

Work out which feature owns the file or behaviour the failure names. For each branch in `automation/features.txt`,
`git diff --name-only origin/bp-dev...origin/<branch>` lists that feature's files.

Propose a fix only if **all** of these hold. Otherwise hand off (step 4) with your diagnosis and no fix:

1. **The failing test is upstream's**, not one of the feature's own files.
2. **The failure names a file the feature owns,** and the fix changes only that feature's files.
3. **No test changes** and no changes to upstream's code. Never make a test pass by skipping or weakening it.
4. **10 changed lines or fewer.**
5. **The fix follows a pattern already in upstream's code.** Cite one place it does, e.g. "as
   `layouts/settings/big_model.py:384` does".
6. **Nothing safety-critical:** the same paths as the conflict rules.

Build the proposal on the feature rebased onto current upstream:

```sh
cd ~/bp-fork && git fetch -q origin
F=<feature>; BASE=$(git rev-parse origin/$F); FP=<fingerprint>
rm -rf /tmp/prop-$F && git worktree add -q --detach /tmp/prop-$F origin/$F && cd /tmp/prop-$F
git rebase -q origin/bp-dev        # if this conflicts: abort, and hand off instead
# make the fix, then:
python3 -m py_compile <changed .py files>
python3 -m unittest <dotted name of the failing test>   # if this machine can run it; say so if it can't
git commit -qam "<area>: <what changed> (proposed by Hermes for issue #<n>)"
git push -q --no-verify origin HEAD:refs/heads/hermes/proposal-$FP
```

Comment on the issue with the proposal, so it survives restarts:

```sh
gh issue comment <n> -R garrison-shoop/openpilot --body "Hermes proposal for $F: <one line>. Branch
hermes/proposal-$FP. <the diff in a diff code block> <!-- hermes-proposal:$FP feature=$F base=$BASE -->"
```

Then post the brief (step 4) with these additions:

> **Proposed fix** (branch `hermes/proposal-<fp>`), following `<file:line>`:
> ```diff
> (the diff)
> ```
> **Checked:** compiles; `<test>` passes locally (or: couldn't run it here, because …).
> **Reply `apply #<n>`** and I'll push it to `<feature>` and run the sync.

Clean up the worktree. Push nothing else.

## 5. Mark the fingerprint handled

Whatever happened (fixed, handed off, or failed), comment on the issue so no later run repeats it:

```sh
gh issue comment <number> -R garrison-shoop/openpilot --body "Hermes: <one-line outcome>. <!-- hermes:XXXX -->"
```

Use the fingerprint from step 1. If the sync later finds a new problem, the fingerprint changes and you'll look again.

## 6. When the owner approves a proposal

When the owner says to apply a proposal (e.g. "apply #15"):

1. Find the newest `<!-- hermes-proposal:FP feature=F base=SHA -->` comment on that issue, and check that the
   branch `hermes/proposal-FP` exists on the fork.
2. `git fetch -q origin`. If `origin/F` no longer equals `SHA`, someone or the sync moved the feature since you
   proposed. Don't push: tell the owner, and propose again on the next run.
3. Push it: `git push --no-verify --force-with-lease=refs/heads/F:SHA origin origin/hermes/proposal-FP:refs/heads/F`
4. Run the sync and report as in step 3.
5. Delete the proposal branch: `git push -q origin :refs/heads/hermes/proposal-FP`.

If the owner rejects it, or asks Claude Code to handle it instead, delete the proposal branch and do nothing else.
Never apply a proposal without an explicit go-ahead in Discord for that issue.
