# Contributing to this fork

This is a personal fork of [BluePilotDev/bluepilot](https://github.com/BluePilotDev/bluepilot), a Ford-focused
fork of sunnypilot, which in turn forks openpilot. It adds a few features of its own on top of BluePilot's `bp-dev`,
and keeps up with upstream automatically. This guide is for people and AI agents alike: read it before you
create a branch, push or change the automation.

**In one sentence:** upstream `bp-dev` is mirrored, each feature lives on its own branch of commits on top of
it, a workflow rebuilds and tests `bp-gs-preview` from those within about 10 minutes of any change, and the car runs `bp-gs`, which only
moves when the owner promotes a build.

```
BluePilotDev/bluepilot bp-dev
        │  fast-forward, within ~10 min
        ▼
      bp-dev ──────────────┬──────────────┬─────────────────────┐
        │                  │              │                     │
     bp-wip            bp-egpu    bp-external-storage    bp-<new feature>
        │                  │              │                     │   each rebased onto bp-dev
        └──────────────────┴──────┬───────┴─────────────────────┘
                                  ▼  bp-dev + every feature, built + unit tests
                            bp-gs-preview
                                  │  "promote", by hand
                                  ▼
                                bp-gs  ◄── the car's comma device installs this
```

## Branches

| Branch | What it is | Who moves it | You may push to it? |
|---|---|---|---|
| `bp-dev` | Upstream BluePilot `bp-dev`, unchanged | **fork sync** (fast-forward only) | **No.** It is a mirror. |
| `bp-wip` | Scratch work on top of `bp-dev`; equal to `bp-dev` when empty | you; **fork sync** rebases it | Yes |
| `bp-egpu`, `bp-external-storage`, … | One feature each, its own commits on top of `bp-dev` | you; **fork sync** rebases them | Yes |
| `bp-gs-preview` | `bp-dev` + every branch in `automation/features.txt`, built and tested | **fork sync** only | **No.** Rebuilt every run. |
| `bp-gs` | What the car runs | **car branch (bp-gs)** workflow only | **No.** Use promote/rollback. |
| `automation` | This branch: workflows, scripts, docs. No code, no shared history | you | Yes |

Tags: `car/<UTC time>` is each build the car ran before a promote; `car-rejected/<UTC time>` is each build a
rollback took off the car. Branches under `retired-*/` and the old `bp-sp-sync-*` lineage are history only:
don't build on them.

`automation` is the default branch because GitHub runs scheduled workflows only from the default branch, and
a branch with upstream's code would also schedule upstream's ~30 workflows in this fork.

## Working on a feature

### Start it

```sh
git fetch origin
git switch -c bp-myfeature origin/bp-dev     # always from bp-dev, never from bp-gs or bp-gs-preview
# ...work and commit...
git push -u origin bp-myfeature
```

Then add `bp-myfeature` on its own line in [`automation/features.txt`](automation/features.txt) on this
branch (the GitHub web editor is fine), and run **Actions → fork sync → Run workflow**, or wait for the next
scheduled run. Once it passes, `bp-gs-preview` contains the feature.

For a quick experiment, commit to `bp-wip` instead: it is already listed, so its commits ride along into
`bp-gs-preview`. Move the work to its own branch once it is a real feature.

### Rules for a feature branch

- **Only its own commits on top of `bp-dev`.** Don't merge `bp-dev` into it (the sync rebases it for you), and
  don't base it on another feature branch. The sync rebuilds `bp-gs-preview` by applying each feature in turn,
  so a branch that also carries another feature's commits applies them twice and fails as a conflict.
- **Features must not depend on each other.** If one ever needs to, the automation has to learn about it first.
- **Order in `features.txt` only matters** when two features change the same lines.
- **Commit messages:** a short `area: what it does` subject, e.g.
  `eGPU: 3X sidebar GPU card shows the chestnut, icon dims with no GPU seated`.

### Keep working on it later

The sync rewrites feature branches whenever upstream moves, so after any sync your local copy is stale:

```sh
git fetch origin
git switch bp-myfeature
git reset --hard origin/bp-myfeature   # nothing unpushed locally
git pull --rebase                      # or this, if you have local commits to keep
```

Push whenever you like. If you push while a sync is running, your push wins: the sync's push uses
`--force-with-lease`, is refused, and the next run picks up your commits.

### When upstream ships the same feature

Upstream's implementation wins. The sync notices most cases on its own: the feature's rebase conflicts, and the
`upstream-sync` issue lists the upstream commits that touched those files, or every commit drops as already
applied. Then:

1. delete the feature's line from `automation/features.txt`;
2. keep the branch for reference by renaming it `retired-<YYYY-MM>/<name>`, or delete it;
3. note the replacement in the comment at the top of `features.txt`
   (e.g. `bp-cangps` was retired for upstream's Car GPS fallback, #345).

## Getting a build into the car

The owner's only test bench is the car, so nothing reaches it without a deliberate promote, and every promote
can be undone.

- **Try the latest:** Actions → **car branch (bp-gs)** → Run workflow → `promote` (ref `bp-gs-preview`, or
  any branch, tag or commit). On the device: Settings → Software → check for updates, then reboot when the
  update is ready.
- **Bad drive:** the same workflow → `rollback`. `bp-gs` goes back to the newest `car/*` tag; run it again
  to go back one more.
- **Device setup (once):** target branch `bp-gs`, via Settings → Software, or over SSH:
  `echo -n bp-gs > /data/params/d/UpdaterTargetBranch`. The updater compares commit hashes, so
  force-moved branches install normally.

## What the sync does

[`fork-sync.yml`](.github/workflows/fork-sync.yml) runs every 10 minutes and on demand. GitHub can't trigger a
workflow from a push to someone else's repository (a webhook on BluePilotDev/bluepilot would need admin access
there), so it polls, cheaply: [`automation/fingerprint.sh`](automation/fingerprint.sh) lists the branch tips
with `git ls-remote` (upstream `bp-dev`, the mirror, every feature, `bp-gs-preview`) and hashes them with
`features.txt` and the automation branch's commit. If a previous run already ended at exactly those inputs, the
run stops after a few seconds. So a push upstream, a push to a feature branch or an edit here is picked up
within about 10 minutes (GitHub's schedule can lag at busy times). A manual run always runs in full.

When something changed, it runs [`automation/sync.sh`](automation/sync.sh):

1. **Mirror:** fast-forwards `bp-dev` to upstream and pushes it immediately (it is upstream verbatim). If
   `bp-dev` has commits upstream lacks, it stops and reports instead of overwriting them.
2. **Rebase:** rebases each branch in `features.txt` onto upstream. A branch with no commits of its own (an
   empty `bp-wip`) is just fast-forwarded.
3. **Build the candidate:** `bp-gs-preview` = upstream + each feature, in `features.txt` order. If nothing
   changed since the last run, it stops here.
4. **Test:** the same steps as upstream's `unit_tests` job: `tools/op.sh setup`, `scons`, `tools/op.sh test`.
5. **Publish:** only if every step passed, one atomic push of the rebased features and `bp-gs-preview`, each
   with `--force-with-lease` against the tip it started from.
6. **Report** ([`automation/report.sh`](automation/report.sh)): problems go in a single open issue labelled
   `upstream-sync`. The run fails, and GitHub notifies the owner, only when the problem is new, so a
   conflict waiting for a human emails once, not every run. A clean run closes the issue.

If anything fails, only `bp-dev` has moved: the features and `bp-gs-preview` keep their last good state.

### When the sync reports a problem

| Issue says | Do this |
|---|---|
| **X conflicts with upstream in: …** | If a listed upstream commit is upstream's own version of X, retire X (see above). Otherwise rebase X onto `bp-dev` by hand, resolve, push. |
| **X: every one of its commits is already in upstream** | Upstream merged it; retire X. |
| **X conflicts with the features listed before it** | Two features touch the same lines: reorder `features.txt`, or merge the two features into one branch. |
| **bp-gs-preview … failed its build, its unit tests or the push** | Open the linked run. Find which feature broke it, e.g. by testing that branch locally, then fix it on its branch. |
| **bp-dev has commits upstream doesn't** | Someone committed to the mirror. Move the commits to a feature branch, then reset `bp-dev` to upstream. |

To rebase a feature by hand:

```sh
git fetch origin && git fetch https://github.com/BluePilotDev/bluepilot.git bp-dev
git switch bp-myfeature && git reset --hard origin/bp-myfeature
git rebase FETCH_HEAD            # resolve, git add, git rebase --continue
git push --force-with-lease
```

## Writing code in this repo

The code branches follow upstream BluePilot's conventions; their `AGENTS.md` is the full guide. The essentials:

- **Layer, don't edit.** BluePilot code goes in its own layer (`bluepilot/`, `openpilot/selfdrive/ui/bp/`, `*BP`
  classes inheriting from the stock or sunnypilot ones). Touch openpilot or sunnypilot files only to wire a
  BluePilot class in, and wrap every such change in `# BluePilot: <why>` … `# End BluePilot`. Fewer
  upstream-file edits mean fewer conflicts each time upstream moves.
- **New processes** are added with `procs +=` in BluePilot's block of `process_config.py`, never by replacing
  stock ones. New params go in BluePilot's section of `params_keys.h`.
- **Tests use `unittest`, not pytest.** Upstream's runner (`tools/op.sh test`, i.e. `tools/test_runner.py`)
  loads tests with unittest, pytest is not installed in CI, and `bluepilot/tests/test_test_files.py` fails any
  test file that contributes no unittest tests.
- **Safety:** this code drives a car. Control changes (`opendbc_repo/opendbc/car/ford/`) need a feature flag and
  a conservative default. Never allow gas and brake together. Keep fallback to stock behaviour.
- **The device:** a comma 3X (AGNOS). Its Python environment (`/usr/local/venv`) is read-only, so a dependency
  added to `uv.lock` does not reach it; vendor it under `bluepilot/vendor` instead.

## For AI agents

- **Never** commit to or push `bp-dev`, `bp-gs-preview` or `bp-gs` (Hermes's `hermes/proposal-*` branches are scratch space for its proposals), and never force-push anything without
  `--force-with-lease`. Moving `bp-gs` is the owner's call: suggest the promote, don't run it.
- Start new work from `origin/bp-dev` on a `bp-<feature>` branch (or `bp-wip`), and add it to
  `automation/features.txt` so it reaches `bp-gs-preview`.
- Re-fetch before touching a feature branch: the sync may have rewritten it since you last looked.
- Don't hand-sync sunnypilot or openpilot. BluePilot's own pipeline keeps `bp-dev` current; this fork only
  follows `bp-dev`.
- Before adding a feature, check whether upstream already has it (`git log origin/bp-dev --grep=<topic>`). If it
  does, use upstream's.
- Don't flash or reconfigure hardware attached to the car (e.g. the eGPU dock) without the owner's explicit
  go-ahead.
- To read this guide from a code branch: `git show origin/automation:CONTRIBUTING.md`.

## The conflict agent

The owner's Hermes agent checks the `upstream-sync` issue every 2 hours and follows
[`automation/agents/resolve-sync-conflict.md`](automation/agents/resolve-sync-conflict.md):

- **Simple conflicts:** both sides only added lines at the same spot, 3 blocks or fewer, nothing safety-critical,
  and the feature's change stays identical. Hermes fixes these itself, pushes the feature branch and runs the sync.
- **Everything else:** handed to the owner in Discord, with a brief ready to paste into Claude Code.
- **A feature breaks one of upstream's tests:** Hermes drafts a small fix in the feature's own files (never a test,
  never upstream's code), pushes it to a `hermes/proposal-<fingerprint>` branch, and posts the diff in Discord. It
  pushes the fix to the feature branch only after the owner replies `apply #<issue>`.

Hermes marks each issue fingerprint it has handled with a `<!-- hermes:... -->` comment on the issue. Change its
behaviour by editing that playbook, not by telling Hermes in chat.

## Maintaining the automation

Files on this branch:

| File | Purpose |
|---|---|
| `.github/workflows/fork-sync.yml` | The sync (polls every 10 minutes). Settings at the top: `UPSTREAM_URL`, `UPSTREAM_BRANCH`, `MIRRORS`, `CANDIDATE`. |
| `.github/workflows/fork-car.yml` | Promote / rollback of `bp-gs`. |
| `automation/features.txt` | The feature list, in apply order. |
| `automation/sync.sh` | `prepare` (mirror, rebase, build the candidate) and `publish` (the push). Records the tips it ends at in `$STATE_DIR/seen`. |
| `automation/fingerprint.sh` | The inputs hash: `remote` (ls-remote, at the start) or `run` (from `seen`, at the end). The end-of-run hash is saved as an Actions cache key, `sync-inputs-<hash>`; it records what the run pushed or saw, not a fresh listing, so a push made during a run still triggers the next one. |
| `automation/report.sh` | The `upstream-sync` issue. |
| `automation/car.sh` | Promote / rollback through the GitHub API. |

- **Token:** both workflows push with the `SYNC_TOKEN` secret, a fine-grained personal access token for this
  repository only, with **Contents** and **Workflows** read/write. Workflows write is needed because upstream
  commits change `.github/workflows/`, which the built-in Actions token may not push. When it expires, both
  workflows fail at their first push: make a new token and replace the secret.
- **What starts the sync:** GitHub's own schedule fires only now and then in this fork (2 of about 100 slots on
  a normal day), so Home Assistant starts it every 10 minutes through the API, with `force=false`, which keeps a run
  with nothing new down to the ~15-second check. The schedule stays as a backstop. Home Assistant needs its own
  fine-grained token: this repository only, **Actions: read and write**, nothing else. Its config:

  ```yaml
  # secrets.yaml
  github_fork_sync_auth: "Bearer github_pat_..."

  # configuration.yaml
  rest_command:
    fork_sync:
      url: https://api.github.com/repos/garrison-shoop/openpilot/actions/workflows/fork-sync.yml/dispatches
      method: POST
      headers:
        Authorization: !secret github_fork_sync_auth
        Accept: application/vnd.github+json
        X-GitHub-Api-Version: "2022-11-28"
      content_type: application/json
      payload: '{"ref": "automation", "inputs": {"force": "false"}}'

  # automations.yaml
  - alias: Fork sync check
    triggers:
      - trigger: time_pattern
        minutes: "/10"
    actions:
      - action: rest_command.fork_sync
  ```

  GitHub answers a good call with `204 No Content`. A `401` means the token expired; a `403` or `404` means it
  lacks Actions write or this repository.
- **Upstream's workflows are off in this fork.** They arrive with upstream's code, and pushes to `bp-dev` would
  start them, but they do nothing useful here. Background jobs in a fork are also what makes GitHub switch a fork's
  Actions off ("workflows aren't being run on this forked repository"); if that banner appears, re-enable Actions in
  the Actions tab. Every sync run disables any active workflow that isn't `fork-*`, which is why it needs
  `actions: write`. To use one of upstream's workflows here, rename it to `fork-<name>.yml` on this branch.
- **Workflow names:** ours are `fork-*.yml` because upstream already has `upstream-sync.yml`, and GitHub treats
  two files at the same path as one workflow.
- **Upstream's tests in a fork:** the test step unsets `GITHUB_REPOSITORY`, because upstream's `bpx_sync`
  tests expect upstream's repository name.
- **Dry run** (pushes nothing):

  ```sh
  git clone --shared --no-checkout <any local clone> /tmp/sync && cd /tmp/sync
  git remote set-url origin https://github.com/garrison-shoop/openpilot.git
  DRY_RUN=1 UPSTREAM_URL=https://github.com/BluePilotDev/bluepilot.git \
    FEATURES_FILE=<automation checkout>/automation/features.txt STATE_DIR=/tmp/sync-state \
    bash <automation checkout>/automation/sync.sh prepare
  ```
