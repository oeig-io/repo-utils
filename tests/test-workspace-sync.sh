#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# tests/test-workspace-sync.sh
#
# The purpose is to prove that workspace-sync.sh records a verdict a person can
# act on for each way a scheduled sync ends - ok, issues, not set up, no
# workspace, overdue, never run - that it never runs twice at once, and that a
# duplicate skill leaves the published skills untouched.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORKSPACE_ROOT="$(cd "$REPO_ROOT/.." && pwd)"

# shellcheck source=fake-org.sh
source "$SCRIPT_DIR/fake-org.sh"

cp -r "$REPO_ROOT/workspace-sync-tool" "$WS/repo-utils/"
mkdir -p "$WS/wi-base"
cp "$WORKSPACE_ROOT/wi-base/refresh-skills.sh" "$WS/wi-base/"

export XDG_STATE_HOME="$T/state"
STATE="$XDG_STATE_HOME/oeig-workspace-sync"
SYNC="$T/bin/oeig-workspace-sync"      # through a symlink, as users install it
ln -s "$WS/repo-utils/workspace-sync-tool/scripts/workspace-sync.sh" "$SYNC"

add_skill() {   # add_skill REPO SKILL — commit a minimal skill to REPO's remote
    local seed="$T/seed-$1"
    printf -- '---\nname: %s\n---\n# %s\n' "$2" "$2" >"$seed/$2.md"
    git -C "$seed" add "$2.md"
    git -C "$seed" commit -q -m "add $2"
    git -C "$seed" push -q "$ORG/$1.git" main
}
result() { sed -n 's/^result=//p' "$STATE/last-run.status"; }
run_sync() { set +e; out=$("$SYNC" "$@" 2>&1); rc=$?; set -e; }

echo "healthy workspace"
new_remote wi-h; add_skill wi-h h-tool; clone_as wi-h wi-h
run_sync
check "exit 0"                         test "$rc" -eq 0
check "result=ok"                      test "$(result)" = ok
check "skills published"               test -e "$WS/.agents/skills/oeig/h-tool/SKILL.md"
check "log kept"                       grep -q "Skills refreshed" "$STATE/last-run.log"
run_sync notice
check "notice is silent"               test -z "$out"
run_sync status
check "status exits 0"                 test "$rc" -eq 0
set +e; out=$("$WS/repo-utils/workspace-sync.sh" status 2>&1); rc=$?; set -e
check "runs through the committed link" test "$rc" -eq 0
check "suggests the short name on PATH" grep -q "Full output: oeig-workspace-sync log" <<<"$out"

echo "a pi package that points outside the workspace"
mkdir -p "$HOME/.pi/agent" "$T/elsewhere/pi-pkg"
cat >"$HOME/.pi/agent/settings.json" <<EOF
{"packages": ["$T/elsewhere/pi-pkg"]}
EOF
run_sync
check "result stays ok"              test "$(result)" = ok
check "the note is recorded"         grep -q "^note.pi" "$STATE/last-run.findings"
check "the note names the path"      grep -q "outside the workspace" "$STATE/last-run.findings"

echo "a pi package whose path does not exist"
cat >"$HOME/.pi/agent/settings.json" <<EOF
{"packages": ["../../nowhere/pi-pkg"]}
EOF
run_sync
check "result=issues"                test "$(result)" = issues
check "the issue names the package"  grep -q "does not exist" "$STATE/last-run.findings"
rm -rf "$HOME/.pi"

echo "a second sync while one runs"
before=$(sed -n 's/^epoch=//p' "$STATE/last-run.status")
flock "$STATE/lock" sleep 3 & holder=$!
sleep 0.5
run_sync
wait "$holder"
check "skips with exit 0"              test "$rc" -eq 0
check "says why"                       grep -q "Another workspace sync is running" <<<"$out"
check "last verdict left alone"        test "$(sed -n 's/^epoch=//p' "$STATE/last-run.status")" = "$before"

echo "stale copy of a renamed repo, holding work"
new_remote wi-s-old; add_skill wi-s-old s-tool; clone_as wi-s-old wi-s-old
echo work >>"$WS/wi-s-old/README.md"; git -C "$WS/wi-s-old" commit -q -am "local work"
rename_remote wi-s-old wi-s-new; clone_as wi-s-new wi-s-new
run_sync
findings="$STATE/last-run.findings"
check "exit 1"                         test "$rc" -eq 1
check "result=issues"                  test "$(result)" = issues
check "names the stale copy"           grep -q "stale copy of renamed wi-s-new" "$findings"
check "names the duplicate skill"      grep -q "skills not refreshed: duplicate skill name 's-tool'" "$findings"
check "published skills untouched"     test -e "$WS/.agents/skills/oeig/h-tool/SKILL.md" -a ! -e "$WS/.agents/skills/oeig/s-tool"
run_sync notice
check "notice says issues"             grep -q "issue(s) need action" <<<"$out"
run_sync status
check "status exits 1"                 test "$rc" -eq 1
check "status lists the repo"          grep -q "^  wi-s-old " <<<"$out"

echo "gh not authenticated"
FAKE_GH_AUTH=fail run_sync
check "exit 1"                         test "$rc" -eq 1
check "result=not-set-up"              test "$(result)" = not-set-up
check "reason recorded"                grep -q "^reason=gh is not authenticated" "$STATE/last-run.status"
run_sync notice
check "notice says not-set-up"         grep -q "not-set-up" <<<"$out"

echo "overdue"
sed -i 's/^result=.*/result=ok/; s/^epoch=.*/epoch=1/' "$STATE/last-run.status"
run_sync notice
check "notice says overdue"            grep -q "has not run since" <<<"$out"
run_sync status
check "status exits 1"                 test "$rc" -eq 1

echo "never run"
XDG_STATE_HOME="$T/state-empty" run_sync notice
check "notice says never run"          grep -q "never run" <<<"$out"

echo "no workspace"
mkdir -p "$T/lone/repo-utils/workspace-sync-tool/scripts"
cp "$WS/repo-utils/workspace-sync-tool/scripts/workspace-sync.sh" "$T/lone/repo-utils/workspace-sync-tool/scripts/"
set +e; XDG_STATE_HOME="$T/state-lone" "$T/lone/repo-utils/workspace-sync-tool/scripts/workspace-sync.sh" >/dev/null 2>&1; rc=$?; set -e
check "exit 1"                         test "$rc" -eq 1
check "result=no-workspace"            grep -q "^result=no-workspace" "$T/state-lone/oeig-workspace-sync/last-run.status"

echo "first run on a fresh workspace (only repo-utils)"
# Last, because adding wi-base to the org would collide with the main
# workspace's plain wi-base copy.
new_remote wi-base
cp "$WORKSPACE_ROOT/wi-base/refresh-skills.sh" "$T/seed-wi-base/"
git -C "$T/seed-wi-base" add refresh-skills.sh
git -C "$T/seed-wi-base" commit -q -m "add refresh-skills.sh"
git -C "$T/seed-wi-base" push -q "$ORG/wi-base.git" main
FRESH="$T/fresh/code/oeig"
mkdir -p "$FRESH/repo-utils"
cp -P "$REPO_ROOT"/*.sh "$REPO_ROOT"/git-utils.conf "$FRESH/repo-utils/"
cp -r "$REPO_ROOT/workspace-sync-tool" "$FRESH/repo-utils/"
set +e; XDG_STATE_HOME="$T/state-fresh" "$FRESH/repo-utils/workspace-sync.sh" >/dev/null 2>&1; rc=$?; set -e
check "exit 0"                         test "$rc" -eq 0
check "result=ok"                      grep -q "^result=ok" "$T/state-fresh/oeig-workspace-sync/last-run.status"
check "wi-base cloned"                 test -x "$FRESH/wi-base/refresh-skills.sh"
check "skills published"               test -e "$FRESH/.agents/skills/oeig/h-tool/SKILL.md"

echo
echo "passed $PASS, failed $FAIL"
if [ "$FAIL" -gt 0 ]; then
    printf '\n--- last output ---\n%s\n--- last log ---\n' "$out"
    cat "$STATE/last-run.log" 2>/dev/null | tail -40
    exit 1
fi
