#!/usr/bin/env bash
# shellcheck disable=SC2034  # T, ORG, WS and friends are for the sourcing test
# tests/fake-org.sh - sourced, never run.
#
# The purpose is to give each test a throwaway oeig workspace and an "org" of
# local bare repos served by a fake `gh`, so tests run offline and never touch
# a real workspace or GitHub. A test sets REPO_ROOT before sourcing.
#
# Provides: T (scratch root, removed on exit), ORG, WS, the helpers below, and
# ok/bad/check for reporting. FAKE_GH_AUTH=fail makes `gh auth status` fail.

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
# A sandbox HOME, so a step that reads the caller's home (the pi package check)
# cannot see the real one - a test must not depend on, or be broken by, what
# the machine running it happens to have installed.
export HOME="$T/home"
mkdir -p "$HOME"
cp -P "$REPO_ROOT"/*.sh "$REPO_ROOT"/git-utils.conf "$WS/repo-utils/"   # -P keeps the workspace-sync.sh link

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
  "auth status") [ "\${FAKE_GH_AUTH:-ok}" = ok ] ;;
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
