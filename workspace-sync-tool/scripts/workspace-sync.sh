#!/usr/bin/env bash
# workspace-sync.sh - keep an oeig workspace current, unattended, and say why not
#
# The purpose of this script is to be the one thing a scheduler runs: clone and
# pull every repo (repo-utils/git-clone-and-pull-all.sh), then republish the
# skills (wi-base/refresh-skills.sh), and record the verdict where a person -
# or a login banner - can read it later. It is important because a sync that
# fails quietly every morning is worse than none: the workspace drifts while
# everyone believes it is current.
#
# The workspace is the directory three levels above this script, so it works
# for any checkout path, and through a symlink: repo-utils/workspace-sync.sh,
# or ~/.local/bin/oeig-workspace-sync.
#
# Usage: workspace-sync.sh [run|status|notice|log]
#   run      (default) sync now; exit 0 when nothing needs a person
#   status   the last run's verdict and every finding; exit 0 when ok and recent
#   notice   one line when the last run needs attention or is overdue; silent
#            otherwise (for a login banner)
#   log      the last run's full output
#
# State lives in ${XDG_STATE_HOME:-~/.local/state}/oeig-workspace-sync/:
#   last-run.status    key=value: finished, epoch, result, issues, notes, ...
#   last-run.findings  one "issue|note<TAB>repo<TAB>reason" line per finding
#   last-run.log       everything the run printed
#
# result= is one of: ok, issues, not-set-up, no-workspace.
# A run is overdue after OEIG_SYNC_STALE_HOURS (default 36) hours. A wrapper
# that installs the runner under another name sets OEIG_WORKSPACE_SYNC_CMD to
# that name, so messages suggest it.

# shellcheck source-path=SCRIPTDIR
set -uo pipefail

SELF=$(readlink -f "${BASH_SOURCE[0]}")
WORKSPACE=$(cd "$(dirname "$SELF")/../../.." && pwd)

# The command to suggest in messages: one a wrapper names in
# OEIG_WORKSPACE_SYNC_CMD, else the short name when it is on PATH and leads
# here, else the workspace's own link (~/code/oeig/repo-utils/...).
if [ -n "${OEIG_WORKSPACE_SYNC_CMD:-}" ]; then
    CMD="$OEIG_WORKSPACE_SYNC_CMD"
elif [ "$(readlink -f "$(command -v oeig-workspace-sync 2>/dev/null)" 2>/dev/null)" = "$SELF" ]; then
    CMD="oeig-workspace-sync"
else
    CMD="${WORKSPACE/#$HOME/\~}/repo-utils/workspace-sync.sh"
fi
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/oeig-workspace-sync"
STATUS="$STATE_DIR/last-run.status"
FINDINGS="$STATE_DIR/last-run.findings"
LOG="$STATE_DIR/last-run.log"
STALE_HOURS="${OEIG_SYNC_STALE_HOURS:-36}"

# --- reading the last run ------------------------------------------------------

# Load last-run.status into S_<key> variables; fail when there is none.
load_status() {
    local key value
    S_finished="" S_epoch=0 S_result="" S_reason="" S_issues=0 S_notes=0
    [ -f "$STATUS" ] || return 1
    while IFS='=' read -r key value; do
        case "$key" in
            finished|epoch|result|reason|issues|notes) printf -v "S_$key" '%s' "$value" ;;
        esac
    done <"$STATUS"
}

# "3h ago" from an epoch.
age_of() {
    local secs=$(( $(date +%s) - $1 ))
    if [ "$secs" -lt 3600 ]; then echo "$((secs / 60))m ago"
    elif [ "$secs" -lt 172800 ]; then echo "$((secs / 3600))h ago"
    else echo "$((secs / 86400))d ago"
    fi
}

is_overdue() { [ $(( $(date +%s) - S_epoch )) -gt $(( STALE_HOURS * 3600 )) ]; }

cmd_status() {
    if ! load_status; then
        echo "No workspace sync has run on this machine yet. Run: $CMD"
        return 1
    fi
    echo "Last sync: ${S_finished} ($(age_of "$S_epoch")) - workspace ${WORKSPACE}"
    case "$S_result" in
        ok)           echo "Result: ok - every repo current, skills refreshed${S_notes:+ (${S_notes} note(s))}" ;;
        issues)       echo "Result: ${S_issues} issue(s) need action" ;;
        not-set-up)   echo "Result: not set up - ${S_reason}" ;;
        no-workspace) echo "Result: no workspace - ${S_reason}" ;;
        *)            echo "Result: ${S_result}" ;;
    esac
    if [ -s "$FINDINGS" ]; then
        # print_findings is the same grouping the git-utils summary uses.
        # shellcheck source=../../git-report.sh
        source "$WORKSPACE/repo-utils/git-report.sh"
        local kind repo reason
        local -a issues=() notes=()
        while IFS=$'\t' read -r kind repo reason; do
            [ -n "${repo:-}" ] || continue
            if [ "$kind" = "note" ]; then notes+=("$repo"$'\t'"$reason")
            else issues+=("$repo"$'\t'"$reason"); fi
        done <"$FINDINGS"
        [ "${#issues[@]}" -gt 0 ] && print_findings "${issues[@]}"
        if [ "${#notes[@]}" -gt 0 ]; then
            echo "Notes (no action needed):"
            print_findings "${notes[@]}"
        fi
    fi
    if is_overdue; then
        echo "Overdue: no sync for more than ${STALE_HOURS}h - is the scheduler installed? (workspace-sync-tool)"
    fi
    echo "Full output: $CMD log"
    [ "$S_result" = "ok" ] && ! is_overdue
}

cmd_notice() {
    if ! load_status; then
        echo "oeig workspace sync has never run here - run: $CMD (schedule it: workspace-sync-tool skill)"
        return 0
    fi
    if [ "$S_result" != "ok" ]; then
        case "$S_result" in
            issues) echo "oeig workspace sync $(age_of "$S_epoch"): ${S_issues} issue(s) need action - run: $CMD status" ;;
            *)      echo "oeig workspace sync $(age_of "$S_epoch"): ${S_result} - run: $CMD status" ;;
        esac
    elif is_overdue; then
        echo "oeig workspace sync has not run since ${S_finished} - run: $CMD status"
    fi
    return 0
}

cmd_log() {
    if [ -f "$LOG" ]; then cat "$LOG"; else echo "No log yet: $LOG"; return 1; fi
}

# --- running -------------------------------------------------------------------

# Run one step, echoing its output and keeping a copy; returns its exit status.
run_step() {
    local title="$1" out="$2"; shift 2
    echo
    echo "##### ${title} #####"
    "$@" 2>&1 | tee "$out"
    return "${PIPESTATUS[0]}"
}

cmd_run() {
    mkdir -p "$STATE_DIR"

    # One sync at a time: a manual run and the scheduler must not interleave
    # pulls. flock is absent on some systems (macOS); then we simply proceed.
    if command -v flock >/dev/null 2>&1; then
        exec 9>"$STATE_DIR/lock"
        if ! flock -n 9; then
            echo "Another workspace sync is running; skipping."
            return 0
        fi
    fi

    # A scheduler hands us a minimal PATH; add where git and gh live on NixOS,
    # nix-on-Linux, Homebrew, and a typical Linux, keeping the caller's first.
    PATH="$PATH:$HOME/.local/bin:$HOME/.nix-profile/bin:/etc/profiles/per-user/${USER:-$(id -un)}/bin"
    PATH="$PATH:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin"
    PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
    export PATH

    # Nobody is at the keyboard: fail instead of waiting for a password,
    # a host-key answer, or a credential-manager dialog.
    export GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never
    export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes}"

    local work started result="ok" reason="" pull_rc=0 skills_rc=0 pi_pkgs_rc=0 line
    work=$(mktemp -d "$STATE_DIR/run.XXXXXX")
    started=$(date +%s)
    export GIT_UTILS_ISSUE_LOG="$work/findings"
    : >"$GIT_UTILS_ISSUE_LOG"

    {
        echo "oeig workspace sync - $(date '+%Y-%m-%d %H:%M:%S %Z') - ${WORKSPACE}"

        # Only repo-utils must exist up front: on a fresh workspace the clone
        # step below brings in everything else, wi-base included.
        if [ ! -x "$WORKSPACE/repo-utils/git-clone-and-pull-all.sh" ]; then
            result="no-workspace"
            reason="repo-utils missing under ${WORKSPACE}"
        elif ! command -v git >/dev/null 2>&1 || ! command -v gh >/dev/null 2>&1; then
            result="not-set-up"
            reason="git or gh is not installed"
        elif ! gh auth status >/dev/null 2>&1; then
            result="not-set-up"
            reason="gh is not authenticated (run: gh auth login)"
        fi

        if [ "$result" = "ok" ]; then
            cd "$WORKSPACE" || exit 1
            run_step "clone and pull" "$work/pull.out" ./repo-utils/git-clone-and-pull-all.sh
            pull_rc=$?
            if [ "$pull_rc" -ne 0 ] && ! grep -q '^issue' "$GIT_UTILS_ISSUE_LOG"; then
                line=$(grep -m1 -i 'error' "$work/pull.out" | cut -c1-100)
                printf 'issue\trepo-utils\tclone-and-pull exited %s: %s\n' "$pull_rc" "${line:-see the log}" >>"$GIT_UTILS_ISSUE_LOG"
            fi

            # The skills index is rebuilt even when some repos need attention:
            # one dirty repo must not freeze everyone's skills.
            if [ ! -x ./wi-base/refresh-skills.sh ]; then
                printf 'issue\twi-base\tskills not refreshed: wi-base is not cloned (check access to the org)\n' >>"$GIT_UTILS_ISSUE_LOG"
            else
                run_step "refresh skills" "$work/skills.out" ./wi-base/refresh-skills.sh
                skills_rc=$?
                if [ "$skills_rc" -ne 0 ]; then
                    grep '^Error:' "$work/skills.out" | sed 's/^Error: *//' | while IFS= read -r line; do
                        printf 'issue\twi-base\tskills not refreshed: %s\n' "$line"
                    done >>"$GIT_UTILS_ISSUE_LOG"
                    grep -q $'^issue\twi-base' "$GIT_UTILS_ISSUE_LOG" ||
                        printf 'issue\twi-base\trefresh-skills.sh exited %s; see the log\n' "$skills_rc" >>"$GIT_UTILS_ISSUE_LOG"
                fi
            fi

            # The pi packages must still point at the workspace. A local package
            # path is RESOLVED, not copied: pi loads the directory the path
            # names, so a path that survives a workspace migration keeps loading
            # a stale copy - and everything still works, which is why it goes
            # unnoticed. On this box pi-zulip loaded from a May backup for six
            # months (2026-12-15).
            if [ -f "$(dirname "$SELF")/pi-packages-check.py" ] && [ -f "$HOME/.pi/agent/settings.json" ]; then
                run_step "check pi packages" "$work/pi-pkgs.out" \
                    python3 "$(dirname "$SELF")/pi-packages-check.py" --workspace "$WORKSPACE"
                pi_pkgs_rc=$?
                if [ "$pi_pkgs_rc" -ne 0 ] || [ -s "$work/pi-pkgs.out" ]; then
                    grep -E '^(issue|note)' "$work/pi-pkgs.out" >>"$GIT_UTILS_ISSUE_LOG"
                fi
            fi

            grep -q '^issue' "$GIT_UTILS_ISSUE_LOG" && result="issues"
        fi

        echo
        echo "##### result: ${result}${reason:+ - $reason} ($(( $(date +%s) - started ))s) #####"
        # The pipe below runs this block in a subshell; hand the verdict out.
        printf '%s\n%s\n' "$result" "$reason" >"$work/verdict"
    } 2>&1 </dev/null | tee "$work/log"

    { read -r result; read -r reason; } <"$work/verdict" 2>/dev/null || result="issues"

    local issues notes
    issues=$(grep -c '^issue' "$work/findings")
    notes=$(grep -c '^note' "$work/findings")
    {
        echo "finished=$(date '+%Y-%m-%d %H:%M:%S %Z')"
        echo "epoch=$(date +%s)"
        echo "result=${result}"
        echo "reason=${reason}"
        echo "issues=${issues}"
        echo "notes=${notes}"
        echo "workspace=${WORKSPACE}"
        echo "host=$(hostname 2>/dev/null || uname -n)"
        echo "user=${USER:-$(id -un)}"
    } >"$work/status"

    # Swap all three files in together, so a reader never sees a mix of runs.
    mv "$work/findings" "$FINDINGS"
    mv "$work/log" "$LOG"
    mv "$work/status" "$STATUS"
    rm -rf "$work"

    [ "$result" = "ok" ]
}

case "${1:-run}" in
    run)          cmd_run ;;
    status)       cmd_status ;;
    notice)       cmd_notice ;;
    log)          cmd_log ;;
    -h|--help)    sed -n '2,/^$/s/^# \{0,1\}//p' "$SELF" ;;
    *)            echo "usage: $(basename "$0") [run|status|notice|log]" >&2; exit 2 ;;
esac
