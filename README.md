# repo-utils

## TOC

- [Summary](#summary)
- [Prerequisites](#prerequisites)
- [Quick Start](#quick-start)
- [Scripts](#scripts)
  - [Reading git-status-all.sh colors](#reading-git-status-allsh-colors)
  - [The closing summary and exit status](#the-closing-summary-and-exit-status)
  - [Renamed repos](#renamed-repos)
  - [Fork remote naming](#fork-remote-naming)
- [Tests](#tests)
- [Additional Helpful Repos](#additional-helpful-repos)

## Summary

The purpose of this directory is to provide automated utilities for managing multiple repositories in the oeig-io organization.

This is important because manual repository synchronization is error-prone and time-consuming when working across many projects.

## Prerequisites

- `gh` CLI, installed and authenticated:
  - install from https://github.com/cli/cli/blob/trunk/docs/install_linux.md, or `nix profile add nixpkgs#gh`
  - authenticate with `gh auth login`

## Quick Start

Bring the whole workspace current — clone, pull, refresh skills, and record the verdict. This is the everyday command, by hand or by schedule:

```bash
./repo-utils/workspace-sync.sh          # sync
./repo-utils/workspace-sync.sh status   # why the last sync needs attention
```

The `workspace-sync-tool` skill ([workspace-sync-tool/SKILL.md](workspace-sync-tool/SKILL.md)) schedules it every morning and holds the fix for every finding listed below.

The individual steps remain for when you want only one of them:

```bash
./repo-utils/git-status-all.sh           # look, change nothing
./repo-utils/git-clone-and-pull-all.sh   # repos only — no skill refresh, no recorded verdict
./repo-utils/git-pull-all.sh             # pull existing repos only
```

## Scripts

| Script | Purpose | Prerequisites |
|--------|---------|---------------|
| `git-clone-and-pull-all.sh` | Clone missing repos from oeig-io, then pull all | `gh` CLI installed and authenticated |
| `git-pull-all.sh` | Pull latest changes from all local repos | Git repositories in sibling directories |
| `git-status-all.sh` | Show branch, tracking, and change status for every repo, colored so red means "action needed" | Git repositories in sibling directories |
| `git-report.sh` | Shared, sourced by the three above — resolves each repo's home base, decides what counts as an issue, and prints the closing summary. Never run directly | — |
| `workspace-sync.sh` | Link to the runner in `workspace-sync-tool/`: clone, pull, refresh skills, and record the verdict | `gh` authenticated |
| `install-mcpc-skill.sh` | Snapshot `mcpc help --skill` into `wi-mcpc/mcpc-tool.md` (re-run after upgrading `@apify/mcpc`) | `mcpc` CLI installed (`npm install -g @apify/mcpc`) |
| `install-nixos-ai-skill.sh` | (Re)generate `wi-nixos/nixos-ai-skill-tool/` from `marceloeatworld/nixos-ai-skill` upstream (shallow clone of `main`, always-latest; gitignored) | Run `./wi-base/refresh-skills.sh` afterward to publish symlinks |

See [git-shortcuts-tool](git-shortcuts-tool/SKILL.md) for the `gs` (git status) and `gp` (add, commit, pull --rebase, push) shell shortcuts used across developer machines.

### Reading git-status-all.sh colors

The purpose of the colors is to let you scan for **red = action needed** without reading every line. Each repo header also shows origin's org in parentheses and, when the repo has them, how many worktrees it does; both are colored so they stand out at a glance — deliberately in **blue**, not yellow, so the eye doesn't read them as the `[ahead]`/`[behind]` warning.

| Signal | Color | Meaning |
|--------|-------|---------|
| On home ref, up to date, clean | none | nothing to do |
| `(non-oeig-io org)` in section header | blue | origin points elsewhere (e.g. personal fork) — informational, not a warning |
| `[N worktrees]` in section header | blue | N linked worktrees exist for this repo (the primary clone is not counted) — informational, not a warning |
| `[behind N]` / `[ahead N]` | yellow | a feature branch drifted from its upstream (on the home branch, the red labels below say it instead) |
| `[on <branch>, not <home>]` / `[detached, not at <home>]` | red | parked off home base — finish up and `git switch` back |
| `[<home> behind N]` | red | your local home branch is stale even while you sit elsewhere |
| `[<home> ahead N (unpushed)]` | red | commits made in the primary clone instead of a worktree |
| `[uncommitted changes]` / `[untracked files]` | red | edited tracked files / files never added |
| `[pinned; <branch> N ahead]` | cyan | repo is pinned to a release tag — informational, and N is how far the default branch has moved past the pin |

`(no upstream)` in the branch line means the branch has no remote configured, so `git pull` cannot run for it. It is reported as an issue in the summary below rather than painted red inline, because the branch line already says it.

The worktree count in a header says how many extra checkouts a repo has. A worktree is a second checkout of the same repo — usually one per in-flight effort — and it lives outside the workspace, so it would otherwise never show up here (see the `git-worktree-tool` skill in `wi-github`). Having one is the recommended way to work on a branch while the primary clone stays on its home branch, so the count is informational: it never counts as an issue and never turns the summary red.

"Home base" is the remote's default branch (usually `main`). External repos whose reference point is something else are declared in `git-utils.conf` via `EXPECTED_REF`: a non-default branch (`idempiere-core` on our production `release-13`) or a release tag the repo is pinned to with `git switch --detach <tag>` (`netbird` at `v0.76.3`). Either way they read as clean rather than red. Set `EXPECTED_ORG` there to the org that owns your canonical repos.

### The closing summary and exit status

The purpose of the last line of every one of these scripts is to be the one thing you read. It answers "is this machine healthy?" without scrolling back through 90 repos.

```
=== All 89 repos good ===            green, exit 0

=== 2 issue(s) need action ===       red, exit 1
  repo-utils                 changes
  secretspec                 pull failed
Notes (no action needed):
  host-stewy                 unborn branch, nothing to pull
Run ./repo-utils/git-status-all.sh for per-repo detail.
```

**Exit status is the machine-readable half.** `0` means every repo is healthy, `1` means at least one issue is listed, so the scripts work under a wrapper that discards the color and the text. `git-clone-and-pull-all.sh` also exits `1` when `gh` is missing or unauthenticated, before it touches anything. Color appears only on a terminal, so a scheduled run logs plain text.

What counts as an issue is defined once, in `repo_issues` in `git-report.sh`, so the per-repo listing and the closing summary can never disagree. The red labels above are issues, as are `no upstream` and the failures of this run (`clone failed`, `pull failed: <reason>`, `fetch failed: <reason>`). What each one means and how to fix it lives in the `workspace-sync-tool` skill → "Read a Failure". An **empty repo** — cloned from an upstream with no commits yet — is a *note*, not an issue.

**Pulls only fast-forward** (`git pull --ff-only`). A primary clone never merges or rebases on its own: if it cannot fast-forward, the summary says so, and the work stays as you left it.

> ⚠️ **Expect red while you work.** `on <branch>, not <home>` fires for a repo parked on a feature branch, which is the normal state while you have a PR open. That is intended — a repo left parked quietly stops receiving updates to its default branch — but it means the summary stays red until you `git switch` back. Use a worktree (see the `git-worktree-tool` skill in `wi-github`) to keep the primary clone on home base if you would rather it never go red.

### Renamed repos

Before cloning, `git-clone-and-pull-all.sh` gives each local `oeig-io` repo its current name, so a renamed repo is never cloned a second time beside its old copy — two copies publish every skill twice and stop `wi-base/refresh-skills.sh`. A repo whose directory name differs from its GitHub name is treated the same way. Nothing is deleted: a stale copy is moved to the sibling `oeig-attic/` (override with `GIT_UTILS_ATTIC`), or left in place and reported when it holds local work. The cases are in the `workspace-sync-tool` skill → "Renamed Repos".

### Fork remote naming

The purpose of this rule is to keep `origin` pointed at the canonical `oeig-io` repo when you contribute through a fork. This is important because `git-status-all.sh` measures "home base" and "behind" against `origin` — if you re-point `origin` at your fork, those signals stop tracking the canonical repo and the guardrails go quiet.

So leave `origin` alone (repo-utils cloned it correctly) and register your fork as a *separate* remote named `fork`, letting `gh` create both (`gh repo fork --remote --remote-name fork`). `gh` emits a URL in whichever protocol it is configured for, which is the only form that authenticates on hosts where `gh` is the sole GitHub credential. With `origin` canonical, the header org label stays `oeig-io` and `[main behind N]` keeps warning you when the canonical branch moves.

> ⚠️ **Warning** — `--remote-name fork` is not optional. By default `gh repo fork` renames `origin` to `upstream` and claims `origin` for your fork — precisely the re-pointing this rule exists to prevent.

> 🔗 **Reference** — The fork/branch/pull-request flow itself — a worktree per change, push to `fork`, `gh pr create`, clean up after merge — lives in the `git-worktree-tool` skill (`wi-github`) → "Contributing From a Fork".

Both scripts operate from the parent directory (where repositories should live).

> ⚠️ **Note** — `git-clone-and-pull-all.sh` and `git-pull-all.sh` exit `1` when they find issues (see [The closing summary and exit status](#the-closing-summary-and-exit-status)). If you wrap them in a pipeline or a script, check the exit status before continuing.

## Tests

The tests build a throwaway org of local bare repos served by a fake `gh`, so they run offline and never touch a real workspace:

```bash
./repo-utils/tests/test-clone-and-pull.sh    # renamed repos, issue labels, summary
./repo-utils/tests/test-workspace-sync.sh    # the runner's verdicts, lock, notices
```

## Additional Helpful Repos

Here are additional repositories you might want to also include for AI reference and assistance.
- https://github.com/idempiere/idempiere/
- https://github.com/idempiere/idempiere.github.io/
- https://github.com/bxservice/idempiere-rest/
- https://github.com/bxservice/idempiere-rest-docs
- https://github.com/anomalyco/opencode/
- https://github.com/badlogic/pi-mono
- https://github.com/paperclipai/paperclip

---

Tags: #tool-git #repo-management
