#!/usr/bin/env bash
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

PASS=0
FAIL=0
ok() { printf '  \033[32mPASS\033[0m %s\n' "$*"; PASS=$((PASS + 1)); }
bad() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; FAIL=$((FAIL + 1)); }
check() { local label="$1"; shift; if "$@"; then ok "$label"; else bad "$label"; fi; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_GLOBAL="$T/gitconfig"   # isolate from the caller's pull.rebase etc.
: >"$GIT_CONFIG_GLOBAL"

ORG="$T/remote/oeig-io"
WS="$T/code/oeig"
mkdir -p "$ORG" "$WS/repo-utils" "$T/bin"
cp "$REPO_ROOT"/*.sh "$REPO_ROOT"/git-utils.conf "$WS/repo-utils/"

# --- the fake org ------------------------------------------------------------
# "old new" lines: what GitHub's redirect would answer for a renamed repo.
: >"$T/renames"

new_remote() {   # new_remote NAME — a bare repo with one commit on main
    local seed="$T/seed-$1"
    git init -q --bare -b main "$ORG/$1.git"
    git init -q -b main "$seed"
    echo "$1" >"$seed/README.md"
    git -C "$seed" add README.md
    git -C "$seed" commit -q -m "init $1"
    git -C "$seed" push -q "$ORG/$1.git" main
}
rename_remote() {   # rename_remote OLD NEW
    mv "$ORG/$1.git" "$ORG/$2.git"
    echo "$1 $2" >>"$T/renames"
}
clone_as() {   # clone_as NAME DIR — clone NAME's current URL into the workspace
    git clone -q "$ORG/$1.git" "$WS/$2"
}
upstream_commit() {   # move upstream ahead of every clone
    local seed="$T/seed-$1"
    echo more >>"$seed/README.md"
    git -C "$seed" commit -q -am "upstream moves"
    git -C "$seed" push -q "$ORG/$1.git" main
}

cat >"$T/bin/gh" <<EOF
#!/usr/bin/env bash
ORG="$ORG"; RENAMES="$T/renames"
case "\$1 \$2" in
  "auth status") exit 0 ;;
  "repo list")   for r in "\$ORG"/*.git; do basename "\$r" .git; done ;;
  "repo clone")  git clone -q "\$ORG/\${3#oeig-io/}.git" ;;
  "api repos/"*)
      name=\${2#repos/oeig-io/}
      if [ -d "\$ORG/\$name.git" ]; then echo "\$name"; exit 0; fi
      new=\$(awk -v o="\$name" '\$1 == o {print \$2}' "\$RENAMES")
      if [ -n "\$new" ]; then echo "\$new"; exit 0; fi
      echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *) echo "fake gh: unhandled: \$*" >&2; exit 2 ;;
esac
EOF
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"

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
