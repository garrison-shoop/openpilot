# Fork automation

This branch (`automation`, the fork's default branch, so its schedule runs) holds only the workflows and
scripts. It shares no history with the code branches.

## Branches

| Branch | What it is | Who moves it |
|---|---|---|
| `bp-dev`, `bp-wip` | BluePilotDev/bluepilot `bp-dev`, verbatim | **upstream sync**, fast-forward only |
| `bp-egpu`, `bp-external-storage` | one feature each, on top of `bp-dev` | **upstream sync**, rebased |
| `bp-next` | `bp-dev` + every feature in `features.txt` | **upstream sync**, only after it builds and passes the unit tests |
| `bp-car` | what the car runs | you, with **car branch** |

## Day to day

- **Try the latest:** Actions → *car branch* → Run workflow → `promote` (ref `bp-next`). On the device:
  Settings → Software → check for updates, then reboot when it says an update is ready.
- **Bad drive:** Actions → *car branch* → `rollback`. Every promote keeps the previous build as tag
  `car/<time>`; every rollback keeps the rejected one as `car-rejected/<time>`.
- **Something blocked:** the sync opens one issue labelled `upstream-sync` (and that run fails, so GitHub
  emails you once). It lists the conflicting files and the upstream commits that touched them.
  - If upstream merged its own version of a feature, delete the feature's line from `features.txt` here and
    retire the branch. That's the default: upstream's implementation wins.
  - Otherwise rebase the feature onto `bp-dev` by hand and push it; the next run carries on.
  The issue closes itself on the next clean run.
- **Run it now:** Actions → *upstream sync* → Run workflow.
- **New feature:** branch from `bp-dev`, commit, push, add the branch name to `features.txt`.

## One-time setup

1. Create a fine-grained personal access token: GitHub → Settings → Developer settings → Fine-grained
   tokens. Repository access: only this fork. Permissions: **Contents: read and write**, **Workflows: read
   and write**. (Workflows is needed because upstream commits change `.github/workflows/`, which the built-in
   Actions token may not push.)
2. Fork → Settings → Secrets and variables → Actions → new repository secret `SYNC_TOKEN` = that token.
3. Point the device at `bp-car` (Settings → Software → target branch, or over SSH:
   `echo -n bp-car > /data/params/d/UpdaterTargetBranch`), then check for updates.

## Local dry run

```
git clone --shared --no-checkout <a local clone> /tmp/sync && cd /tmp/sync
git remote set-url origin https://github.com/garrison-shoop/openpilot.git
DRY_RUN=1 UPSTREAM_URL=https://github.com/BluePilotDev/bluepilot.git \
  FEATURES_FILE=<this branch>/automation/features.txt STATE_DIR=/tmp/sync-state \
  bash <this branch>/automation/sync.sh prepare
```
