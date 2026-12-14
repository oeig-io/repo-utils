#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# tests/test-git-status-all.sh
#
# The purpose is to prove that git-status-all.sh reports how many linked
# worktrees a repo has, in the same informational blue it uses for a
# non-canonical org, and that a worktree count never counts as an issue.
# It builds a throwaway workspace, so it runs offline and never touches a
# real one.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# shellcheck source=fake-org.sh
source "$SCRIPT_DIR/fake-org.sh"

# --- scenarios -----------------------------------------------------------------
# A: two linked worktrees
new_remote wi-a; clone_as wi-a wi-a
git -C "$WS/wi-a" worktree add -q -b feat-one "$T/worktree/wi-a/feat-one"
git -C "$WS/wi-a" worktree add -q -b feat-two "$T/worktree/wi-a/feat-two"

# B: one linked worktree
new_remote wi-b; clone_as wi-b wi-b
git -C "$WS/wi-b" worktree add -q -b feat-one "$T/worktree/wi-b/feat-one"

# C: primary clone only
new_remote wi-c; clone_as wi-c wi-c

# --- run -----------------------------------------------------------------------
set +e
out=$("$WS/repo-utils/git-status-all.sh" 2>&1)
rc=$?
set -e

header() { printf '%s\n' "$out" | grep -m1 "^=== $1 "; }
summary() { printf '%s\n' "$out" | sed -n '/repos good\|issue(s) need action/,$p'; }
has() { printf '%s\n' "$1" | grep -qF -- "$2"; }
has_not() { ! printf '%s\n' "$1" | grep -qF -- "$2"; }

echo "worktree count"
check "A: counts two worktrees"    has "$(header wi-a)" "[2 worktrees]"
check "B: counts one worktree"     has "$(header wi-b)" "[1 worktree]"
check "C: no count without one"    has_not "$(header wi-c)" "worktree"
check "the count is not an issue"  has_not "$(summary)" "worktree"
check "exit status is 0"           test "$rc" -eq 0
check "all repos good"             has "$out" "All 3 repos good"

echo "color"
# A terminal makes the script emit color, so run it under a pty to see it.
set +e
colored=$(TERM=xterm-256color script -qec "$WS/repo-utils/git-status-all.sh" /dev/null 2>&1)
set -e
BLUE=$(printf '\033[34m')
CYAN=$(printf '\033[36m')
check "the count is blue"          has "$colored" "${BLUE}[2 worktrees]"
check "the header stays cyan"      has "$colored" "${CYAN}=== wi-a "

echo
echo "passed $PASS, failed $FAIL"
if [ "$FAIL" -gt 0 ]; then
    printf '\n--- script output ---\n%s\n' "$out"
    exit 1
fi
