#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# tests/test-clone-and-pull.sh
#
# The purpose is to prove that git-clone-and-pull-all.sh gives a renamed repo
# its new name without losing anything, and that the closing summary names the
# states that need a person. It builds a throwaway "org" of bare repos and a
# fake `gh` that serves it, so it runs offline and never touches a real
# workspace.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# shellcheck source=fake-org.sh
source "$SCRIPT_DIR/fake-org.sh"

# --- scenarios -----------------------------------------------------------------
# A: renamed, new name free -> moved; its worktree still works
new_remote wi-a-old; clone_as wi-a-old wi-a-old
git -C "$WS/wi-a-old" worktree add -q -b feat "$T/worktree/wi-a-old/feat"
rename_remote wi-a-old wi-a-new

# B: renamed, new name already cloned, stale copy clean -> set aside, .env kept
new_remote wi-b-old; clone_as wi-b-old wi-b-old
echo ".env" >"$WS/wi-b-old/.git/info/exclude"; echo "SECRET=x" >"$WS/wi-b-old/.env"
rename_remote wi-b-old wi-b-new; clone_as wi-b-new wi-b-new

# C: renamed, new name already cloned, stale copy holds a commit -> untouched
new_remote wi-c-old; clone_as wi-c-old wi-c-old
echo work >>"$WS/wi-c-old/README.md"; git -C "$WS/wi-c-old" commit -q -am "local work"
rename_remote wi-c-old wi-c-new; clone_as wi-c-new wi-c-new

# D: deleted upstream -> note, untouched
new_remote wi-d; clone_as wi-d wi-d; rm -rf "$ORG/wi-d.git"
git -C "$WS/wi-d" remote set-url origin "$ORG/wi-d.git"

# E: commit straight onto main, upstream unchanged -> pull succeeds, still reported
new_remote wi-e; clone_as wi-e wi-e
echo work >>"$WS/wi-e/README.md"; git -C "$WS/wi-e" commit -q -am "committed on main"

# F: commit on main AND upstream moved -> cannot fast-forward
new_remote wi-f; clone_as wi-f wi-f
echo work >"$WS/wi-f/local.txt"; git -C "$WS/wi-f" add local.txt; git -C "$WS/wi-f" commit -q -m local
upstream_commit wi-f

# G: untracked file and parked on a branch
new_remote wi-g; clone_as wi-g wi-g
git -C "$WS/wi-g" switch -q -c parked; touch "$WS/wi-g/new.txt"

# H: healthy
new_remote wi-h; clone_as wi-h wi-h; upstream_commit wi-h

# I: in the org but never cloned -> cloned
new_remote wi-i

# J: renamed by case only (WI-J -> wi-j), new spelling not cloned -> moved
new_remote WI-J; clone_as WI-J WI-J; rename_remote WI-J wi-j

# K: renamed by case only, both spellings cloned -> old one set aside
new_remote WI-K; clone_as WI-K WI-K; rename_remote WI-K wi-k; clone_as wi-k wi-k

# --- run -----------------------------------------------------------------------
set +e
out=$(GIT_UTILS_ATTIC="$T/attic" "$WS/repo-utils/git-clone-and-pull-all.sh" 2>&1)
rc=$?
set -e
summary=$(printf '%s\n' "$out" | sed -n '/issue(s) need action/,$p')
has() { printf '%s\n' "$summary" | grep -qF -- "$1"; }
said() { printf '%s\n' "$out" | grep -qF -- "$1"; }

echo "renamed repos"
check "A: moved to the new name"           test -d "$WS/wi-a-new/.git" -a ! -e "$WS/wi-a-old"
check "A: origin points at the new name"   test "$(git -C "$WS/wi-a-new" remote get-url origin)" = "$ORG/wi-a-new.git"
check "A: pulled after the move"           git -C "$WS/wi-a-new" rev-parse --verify -q origin/main
check "A: its worktree still resolves"     git -C "$T/worktree/wi-a-old/feat" status --short
check "B: stale copy left the workspace"   test ! -e "$WS/wi-b-old" -a -d "$WS/wi-b-new/.git"
check "B: set aside with its .env intact"  bash -c "grep -q SECRET=x '$T'/attic/wi-b-old-*/.env"
check "C: stale copy with work untouched"  test -d "$WS/wi-c-old/.git"
check "C: reported as needing a person"    has "stale copy of renamed wi-c-new, holding 1 unpushed commit(s)"
check "D: deleted repo left in place"      test -d "$WS/wi-d/.git"
check "D: noted as gone upstream"         said "no longer in oeig-io"
check "I: missing repo cloned"             test -d "$WS/wi-i/.git"
check "J: case-only rename moved"         test -d "$WS/wi-j/.git" -a ! -e "$WS/WI-J"
check "J: origin uses the new spelling"   test "$(git -C "$WS/wi-j" remote get-url origin)" = "$ORG/wi-j.git"
check "K: old spelling set aside"         bash -c "test ! -e '$WS/WI-K' -a -d '$WS/wi-k/.git' && ls -d '$T'/attic/WI-K-* >/dev/null"

echo "closing summary"
check "exit status is 1"                   test "$rc" -eq 1
check "E: unpushed commit on main"         has "wi-e"
check "E: labelled main ahead 1"           has "main ahead 1 (unpushed)"
check "F: says why the pull failed"        has "pull failed: local commits diverge from upstream (cannot fast-forward)"
check "G: parked branch named"             has "on parked, not main"
check "G: untracked files named"           has "untracked files"
check "H: healthy repo not listed"         bash -c "! printf '%s\n' \"\$1\" | grep -q '^  wi-h '" _ "$summary"
check "H: healthy repo pulled"             test "$(git -C "$WS/wi-h" rev-parse HEAD)" = "$(git -C "$WS/wi-h" rev-parse origin/main)"
check "no escape codes off a terminal"     bash -c "! printf '%s' \"\$1\" | grep -q $'\033'" _ "$out"

echo
echo "passed $PASS, failed $FAIL"
if [ "$FAIL" -gt 0 ]; then
    printf '\n--- script output ---\n%s\n' "$out"
    exit 1
fi
