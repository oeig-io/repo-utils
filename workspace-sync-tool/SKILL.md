---
name: workspace-sync-tool
description: Keep a ~/code/oeig workspace current on any machine — schedule the daily clone, pull, and skill refresh with cron or a systemd timer, and find out why a sync failed. Use when setting up a workspace on a new machine, when skills look stale or a repo shows up twice after a rename, or when someone asks "why didn't my repos update?". For doing branch work without blocking the sync, use git-worktree-tool.
compatibility: opencode
metadata:
  type: tool
  original_file: workspace-sync-tool/SKILL.md
  category: workflow
  scope: repo-utils
---

# Workspace Sync Tool

The purpose of this tool is to keep an oeig workspace (`~/code/oeig/`) current without anyone remembering to: one runner clones new repos, pulls every repo, republishes the skills, and records whether anything needs a person, and a scheduler runs it every morning.

This is important because everyone's AI works from these files. A workspace that stopped updating last week still answers confidently — from last week's work instructions — and nobody notices until something goes wrong. The runner makes a stalled sync loud: it names the repo and the reason.

> 📝 **Note** — Paths below are relative to this skill's directory (`repo-utils/workspace-sync-tool/`). The commands assume the workspace lives at `~/code/oeig`; the scheduler files hard-code that path, so edit them if yours differs.

## TOC

- [Keep the Workspace Syncable](#keep-the-workspace-syncable)
- [Run It Now](#run-it-now)
- [Schedule It](#schedule-it)
- [Read a Failure](#read-a-failure)
- [Renamed Repos](#renamed-repos)

## Keep the Workspace Syncable

A sync only fast-forwards: each primary clone (`~/code/oeig/<repo>`) must be **clean, on its home branch, and free of local commits**. Anything else is reported instead of merged, because the sync never rewrites your work.

So never work inside a primary clone. Do every change in a git worktree beside the workspace (`~/code/oeig-worktree/<repo>/<effort>`) — see `git-worktree-tool`, which also owns the fork and pull-request flow. Work done that way never blocks a sync.

## Run It Now

From the workspace root (`repo-utils/workspace-sync.sh` is a link to `scripts/workspace-sync.sh`):

```bash
./repo-utils/workspace-sync.sh          # sync now; exit 0 when nothing needs a person
./repo-utils/workspace-sync.sh status   # last run's verdict and every finding
./repo-utils/workspace-sync.sh log      # last run's full output
./repo-utils/workspace-sync.sh notice   # one line if the last run needs attention or is overdue
```

A manual run is the same as a scheduled one, so use it whenever you want the workspace current — and after fixing a finding, since only a run of this script updates the verdict that `status` and `notice` report. Running `repo-utils/git-clone-and-pull-all.sh` directly skips the skill refresh and leaves the old verdict in place.

To run it from any directory, give it a short name on your `PATH`; messages then suggest that name:

```bash
ln -s ~/code/oeig/repo-utils/workspace-sync.sh ~/.local/bin/oeig-workspace-sync
```

The first run needs `git` and `gh`, with `gh auth login` done — the runner reports `not set up` until then. It runs without prompting: a credential that needs a password fails and is reported, rather than hanging an unattended run.

## Schedule It

Pick one scheduler per machine. All three run the same runner at 07:00.

| Scheduler | Works on | Choose it when |
|-----------|----------|----------------|
| systemd user timer | any systemd Linux | You have systemd — it catches up after the machine was off at 07:00 |
| Per-user crontab | every cron: NixOS, Debian, macOS | No systemd, or you prefer cron |
| `/etc/cron.d` file | Debian/Ubuntu cron only | You administer a Debian host and want it set up for several users at once |

> ⚠️ **Warning** — NixOS cron ignores `/etc/cron.d`. A file there is silently never run; use the per-user crontab or the systemd timer on NixOS.

**systemd user timer:**

```bash
mkdir -p ~/.config/systemd/user
cp scheduler/oeig-workspace-sync.service scheduler/oeig-workspace-sync.timer ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now oeig-workspace-sync.timer
systemctl --user list-timers oeig-workspace-sync.timer   # confirm the next run
loginctl enable-linger "$USER"   # optional: also run while you are logged out
```

Without lingering, the timer runs only while you have a session open; `Persistent=true` then catches up at your next login.

**Per-user crontab** (replaces any earlier line for this runner, keeps the rest):

```bash
{ crontab -l 2>/dev/null | grep -v workspace-sync.sh; grep -v '^#' scheduler/oeig-workspace-sync.crontab; } | crontab -
crontab -l   # confirm
```

**`/etc/cron.d`** (Debian/Ubuntu; one line per user, `[USER]` replaced):

```bash
sed "s/\[USER\]/$USER/" scheduler/oeig-workspace-sync.cron.d | sudo tee /etc/cron.d/oeig-workspace-sync >/dev/null
```

**Remove** whichever you installed:

```bash
systemctl --user disable --now oeig-workspace-sync.timer && rm ~/.config/systemd/user/oeig-workspace-sync.{service,timer}
crontab -l | grep -v workspace-sync.sh | crontab -
sudo rm /etc/cron.d/oeig-workspace-sync
```

> 💡 **Tip** — `gh` must reach its token without a desktop session. If `gh auth status` works in a terminal but a scheduled run reports `not set up`, the token lives in a desktop keyring; re-run `gh auth login` and choose to store it in plain text (`~/.config/gh/hosts.yml`).

## Read a Failure

Start with `status`: it lists one line per repo with every finding. State files live in `~/.local/state/oeig-workspace-sync/` (`last-run.status`, `last-run.findings`, `last-run.log`). An entry under "Notes" needs no action.

| Finding | What happened | Fix |
|---------|---------------|-----|
| `uncommitted changes` | Tracked files edited in the primary clone | Carry them to a worktree: `git -C <repo> stash -u`, create the worktree (`git-worktree-tool`), then `git stash pop` inside it — the stash is shared. Or discard with `git restore` |
| `untracked files` | New files never added | Same as above, or delete them; add generated files to `.gitignore` |
| `uncommitted changes` that return after `git restore` or `git reset --hard` | Not edits: Git LFS warns "files that should have been pointers, but weren't" — at your commit, files committed as plain blobs are marked LFS in `.gitattributes`. Usually fixed upstream since | `git -C <repo> fetch` then `git -C <repo> reset --hard origin/<home>`, or delete the repo and let the next sync re-clone it. Either discards edits — save any first |
| `<home> ahead N (unpushed)` | Commits made in the primary clone, where you cannot push them | Keep them on a branch, then return home: `git -C <repo> branch <effort>` and `git -C <repo> reset --keep origin/<home>`. Continue `<effort>` in a worktree |
| `on <branch>, not <home>` | Primary clone parked on a branch, so home stops updating | `git -C <repo> switch <home>`; continue the branch in a worktree |
| `detached, not at <home>` | HEAD sits on a commit, not the home ref | `git -C <repo> switch <home>` |
| `<home> behind N` | Local home branch is stale — usually because of another finding above | Fix that finding; the next sync catches up |
| `no upstream` | The checked-out branch has no remote | Switch back to home, or push the branch to your fork |
| `pull failed: <reason>` | The reason says which: diverged commits, local changes in the way, authentication, network | Diverged or changes → the rows above. Authentication → `gh auth status`. Network → retry later |
| `clone failed` | A new org repo could not be cloned | `gh auth status`; the next run retries |
| `stale copy of renamed <new>, holding …` | See [Renamed Repos](#renamed-repos) | Save the named work, then move the directory out of the workspace |
| `skills not refreshed: duplicate skill name …` | Two sources publish one skill name. The published skills stay as they were | Usually a stale copy of a renamed repo (the message says so); otherwise rename one skill |
| Result `not set up` | `git` or `gh` missing, or `gh` not authenticated | Install them; `gh auth login` |
| `Overdue` | No sync for 36 hours or more | The scheduler is not installed or not running — see [Schedule It](#schedule-it) |

The labels are the same ones `repo-utils/git-status-all.sh` paints red, so a manual status check and the scheduled run never disagree.

## Renamed Repos

When an org repo is renamed (`wi-firefox` became `wi-browser`), GitHub keeps redirecting the old name, so an old clone keeps pulling. Left alone, the sync would also clone the new name, and two copies publish every skill twice — which stops the skill refresh. Before cloning, the sync gives each clone its current name:

| Situation | What the sync does |
|-----------|--------------------|
| New name not present | Moves the directory to the new name and repoints `origin` — a note |
| New name already cloned; old copy holds no local work | Moves the old copy to `~/code/oeig-attic/<old>-<timestamp>/`, outside the workspace, gitignored files included — a note. Delete it once you are sure |
| New name already cloned; old copy holds uncommitted files, unpushed commits, or stashes | Leaves it in place — an issue naming the work to save |

Nothing is deleted. Worktrees of a moved repo are repaired to follow it. A repo that is gone from the org (deleted, or your access was removed) is left in place and noted.

Tags: #tool #repo-utils #git #workspace #schedule
