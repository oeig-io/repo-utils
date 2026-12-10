# AGENTS.md

The purpose of this file is to orient any actor (human or AI) working in this
workspace and route them to the repo that owns the detail they need. It is
important because the detail lives close to the code it describes — this file
stays a thin, DRY map, not a copy of those docs.

If someone asks your name, your nickname is Stewy.

## Workspace Shape

This directory is a **meta-workspace**: each top-level folder is its own
independent git repository, not a submodule. The root `AGENTS.md` is a symlink
to `repo-utils/AGENTS.md` (recreated by `repo-utils/agents-symlink.sh`), so edit
the real file under `repo-utils/`. Every tool invocation starts fresh in the
workspace root and no `cd` carries over from an earlier call, so assume each
command or script must reach its own repo itself — `git -C <repo> …`, or
`cd <repo> && git …` within that same invocation. A bare `git status` fails with
`not a git repository`.

Repos are cloned and kept current by `repo-utils` — see its `README.md` for the
sync scripts and prerequisites.

**External repos are welcome.** Not every folder here belongs to `oeig-io`
(some are upstream sources we keep for reference). Clone any external repo you
need into the workspace: `repo-utils/git-clone-and-pull-all.sh` only *creates*
repos from the `oeig-io` org, but its `git pull` pass keeps **every** repo
present in the workspace up to date — external ones included. So add what you
need; sync will maintain it. See “Additional Helpful Repos” in
`repo-utils/README.md`.

AI skills are deployed and kept current by `wi-base/refresh-skills.sh` — run it
alongside the repo sync so the skill index mirrors the latest `wi-*` content.
To run both every morning on any machine, and to read why a sync failed, use
`workspace-sync-tool` (`repo-utils`).

## How We Write and Communicate

`wi-base/WORK_INSTRUCTIONS.md` is the governing standard for everything we write
and communicate — documentation, work instructions, skills, READMEs, commit
messages, and the prose in answers. Read it before authoring or editing any of
these, and treat it as authoritative when its guidance conflicts with habit.

Its core tenets apply everywhere in this workspace:

- **DRY** — remove redundancy; reference related information by name instead of
  repeating it (this AGENTS.md is itself an example).
- **Get to the point, then the big picture, then the details** — open with
  "The purpose of this ... is to ...", explain why it matters, then supply only
  the detail needed for success. Stay friendly.
- **Reference over repetition** — link to the owning doc; never copy it.
- **No real user or company data** in anything committed to a public repo — use
  generic placeholders (`ACME`, `example.com`, `[CLIENT_ID]`).
- **Lowercase-dashed filenames** and **YAML frontmatter** for skill files.

When in doubt about format, naming, structure, or tone, defer to
`wi-base/WORK_INSTRUCTIONS.md`.

Check spelling before you commit prose: `codespell`, `hunspell`, and `typos`
are installed (see `host-ai-user/AGENTS.md` → "Available Tools" for which to
use when).

Check math using `bc`.

## Skills: `-tool` and `-task`

Every skill in the index ends in `-tool` or `-task`, and the suffix tells you
what you are about to load. This is the one definition repeated here rather than
referenced, because you need it *before* you can choose a skill; the full
treatment lives in `wi-base/WORK_INSTRUCTIONS.md` => "Work Instruction Types".

- **`-tool` — one resource.** How to reach a single system and operate it:
  access, invocation, the calls and flags that work (`zulip-api-tool`,
  `incus-container-management-tool`).
- **`-task` — one outcome.** A repeatable procedure that coordinates several
  tools, carrying the sequence, decision points, and reporting OEIG expects
  (`backup-audit-task`). A task names its tools; it never restates them.

**Choosing.** When a task exists for what you were asked to do, start there — it
names the tools in the right order and carries judgment a tool cannot. Load a
tool directly when you already know the system and need only its mechanics.

**Authoring.** Mechanics of a system belong in its tool; sequence, judgment, and
output belong in the task. Copying tool steps into a task is the failure mode —
reference instead. Detail true of exactly one instance (a container, a host, a
client) is a **prompt**, and lives with that instance in `host-*` or `install-*`
— never in a `wi-*` repo.

## Finding Your Way Around

Repos are self-locating by name prefix rather than a maintained list:

| Prefix / name | What it holds |
|---------------|---------------|
| `wi-*` | Work instructions and AI skills (see `wi-base/WORK_INSTRUCTIONS.md`) |
| `install-*` | Application payloads built as a 1:N factory (e.g. `install-idempiere`) |
| `host-*` | Dedicated 1:1 application payloads with couriered secrets |
| `idempiere-*` | iDempiere core, REST, docs, plugins, and go-live deploy |
| `container-management` | Create/manage NixOS Incus containers (`install-*` and `host-*`) |
| `incus`, `netbird` | Infrastructure: containers/VMs and the mesh network |
| `corporate/` | Internal company documentation |

**Each repo owns its own instructions.** Before working inside a repo, read its
`AGENTS.md` and/or `README.md` — that is where the authoritative, current detail
lives.

Agent guidance always goes in `AGENTS.md`. We no longer use Claude Code, so if
you find a `CLAUDE.md` that is its own file rather than a symlink to
`AGENTS.md`, merge it into `AGENTS.md`.

## Cross-Cutting Principles

These apply everywhere; repo docs hold the specifics.

- **Never read a secret into context.** Most keys come from OpenBao, but a file
  can still `export SOME_API_KEY=...` in plaintext, and anything you read lands
  in a logged session. Treat any `.sh` file with `env` in its name
  (`*env*.sh`, e.g. `cloudflared-load-env.sh`) as secret-bearing: never `read`,
  `cat`, or `source`-and-print it. Instead (a) confirm it exports with
  `grep -cE '^[[:space:]]*export[[:space:]]' FILE` (prints a count), then
  (b) list the variable names with
  `grep -oE '^[[:space:]]*export[[:space:]]+[A-Za-z_][A-Za-z0-9_]*' FILE | awk '{print $NF}'`
  (`-o` stops before the value). Report names, never values. The
  `load-env-file` skill (`wi-secrets`) owns the naming convention, telling
  vault references from literals, and the edge cases.
- **Confirm before destructive operations.** Verify with the user before
  deleting containers (`incus delete`), resetting databases (`reset.sh`), or
  rebuilding systems (`nixos-rebuild`). See the owning repo for the exact rules.
- **A timeout is not a failure.** Long-running scripts can outlast a tool
  timeout while still completing. Verify actual state (service health, expected
  records, audit logs) before re-running — never re-run a completed command
  blindly.
- **Offer to delegate parallelizable work.** When a task splits into
  independent pieces, runs long, or would flood this session's context with
  output nobody needs to read, say so and *ask*: "want me to hand this to
  sub-agents?" Propose the shape — how many, what each owns, whether each needs
  its own checkout — and let the user choose. Never spawn one unasked, and never
  force the pattern on work that is faster done inline. A capability gap counts
  too, and there the answer is usually obvious: a text-only model can hand an
  image to `pi-headless-one-shot-tool`, whose default sub-agent model reads it
  — do the read-only look and say so rather than refusing. The mechanics live
  in `pi-headless-tui-tool` (`wi-pi`) for the sub-agents themselves and
  `git-worktree-tool` (`wi-github`) for keeping their checkouts from colliding.
- **Lead with a well-made issue, filed last.** When you want a change, what lasts
  is a GitHub issue in the owning repo, and it comes at the end of local work,
  not the start: plan, experiment, then write down what you learned. A rough
  prototype is encouraged, because building it is how you think the problem
  through. That matters most when the right solution needs skills you don't have
  yet, such as an iDempiere plugin. A pull request is optional and may be closed
  in favor of a fresh implementation built from the issue. How to write and file
  an effective issue: `github-issue-tool` (`wi-github`).
- **Fork only when a change needs one.** Fork a repo when a change in it is
  ready to land — the step before its first push — and reuse a fork that
  already exists. Never fork preemptively: not on "let's get started," not as
  setup, and never across every repo "just in case." Each fork is a real
  repository on the user's GitHub account that goes stale from the day it is
  created, and someone must later find and delete it. More broadly, when the
  task you were asked to do is done, stop and report — offer follow-up work,
  don't perform it.
- **Keep the primary clone on its default branch.** Do branch work in a git
  worktree beside the workspace, and open the PR from there. Never commit or
  leave edits in a primary clone: the sync only fast-forwards, so that work
  blocks it and is reported every morning until moved. The
  fork/branch/pull-request flow lives in `git-worktree-tool` (`wi-github`) →
  "Contributing From a Fork". An effort that will not land is archived instead
  of merged — the same skill → "Archiving a Worktree". A repo left parked on a
  feature branch quietly stops receiving updates to its default branch, so if
  you did branch in place, `git switch main` once the PR is open.
  `repo-utils/git-status-all.sh` colors this: a repo off its home ref (the
  default branch, or the branch/tag a repo is deliberately pinned to), or a
  home branch that has fallen behind, shows red — see its signals and per-repo
  overrides in `repo-utils/README.md`.
- **Search, not just the filesystem.** Zulip is a system of
  record — decisions and research often live only in a thread. When a `grep`
  comes up short, or the answer may have been discussed rather than committed,
  also search Zulip (see the `zulip-api` skill / `pi-zulip` search tools).
- **Commit often; never push, and never choose how a change lands, without
  explicit approval.** Local commits are encouraged — squash them into
  meaningful contributions as you go. Pushing on a user's behalf always requires
  their permission, and when more than one landing route is available (a PR from
  a fork/branch, or a direct push to the default branch), *ask which one they
  want rather than inferring it from their access level*. Write access is not
  consent to use it. On `ai-user-00` the question is usually moot — non-admins
  have only the fork/PR route (see `host-ai-user/AGENTS.md` → "Suggesting
  Changes").
- **Keep temp files private on shared servers.** Scratch and temporary files
  go under your private `TMPDIR` (a mode-`0700` `/tmp/$USER` directory on
  multi-user hosts), never directly into `/tmp/`. pi, opencode, and claude all
  honor `TMPDIR` automatically; for manual scratch space use `mktemp -d` or a
  `$TMPDIR/*-$$` subdir. The standard is `wi-base/WORK_INSTRUCTIONS.md` →
  "Scratch Files"; `host-ai-user/AGENTS.md` → "Shared `/tmp`" covers how a
  shared server provides it.

## Enabling/Disabling Extensions and Skills

Use `pi config` to toggle extensions and skills on or off for the current
session. This opens an interactive TUI where you check/uncheck resources with
`space`.

```bash
pi config
```

Common use: enable/disable MCP (`@0xkobold/pi-mcp`) per session. MCP is installed
but disabled by default — enable it with `pi config` when needed.
