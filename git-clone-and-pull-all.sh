#!/usr/bin/env bash

# Clone missing repos from oeig-io organization and pull all

# Get the directory where this script is located, then navigate up
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "${SCRIPT_DIR}/.." || exit 1

# Source configuration
source "${SCRIPT_DIR}/git-utils.conf"
source "${SCRIPT_DIR}/git-report.sh"

# Check if gh CLI is installed
if ! command -v gh &>/dev/null; then
    echo "Error: gh CLI is not installed"
    echo "Install from https://cli.github.com/"
    exit 1
fi

# Check if gh CLI is authenticated
if ! gh auth status &>/dev/null; then
    echo "Error: gh CLI is not authenticated"
    echo "Run 'gh auth login' to authenticate"
    exit 1
fi

# Findings from this pass and from the pull pass below land in one file, so the
# run ends with a single closing verdict instead of two half-reports. The pull
# pass prints it (and sets the exit status) because it sweeps more repos than
# this pass sees. A caller that already exported GIT_UTILS_ISSUE_LOG (the
# workspace-sync runner) keeps its own file and reads the findings afterward.
if [ -z "${GIT_UTILS_ISSUE_LOG:-}" ]; then
    ISSUE_LOG=$(mktemp "${TMPDIR:-/tmp}/oeig-git-utils-issues.XXXXXX")
    trap 'rm -f "$ISSUE_LOG"' EXIT
    export GIT_UTILS_ISSUE_LOG="$ISSUE_LOG"
fi

# Get all repos from oeig-io organization using gh CLI
echo "${COLOR_INFO}${DELIMITER} Fetching repos from oeig-io organization ${DELIMITER}${COLOR_RESET}"
mapfile -t REMOTE_REPOS < <(gh repo list oeig-io --limit 1000 --json name -q '.[].name')

if [ ${#REMOTE_REPOS[@]} -eq 0 ]; then
    echo "No repos found or gh CLI not authenticated"
    exit 1
fi

echo "Found ${#REMOTE_REPOS[@]} remote repositories"

# --- Renamed repos ------------------------------------------------------------
# GitHub keeps redirecting a renamed repo's old name, so a stale clone still
# pulls fine — but the clone pass below would also clone the new name, leaving
# two copies of one repo and two sources for every skill in it, which stops
# wi-base/refresh-skills.sh. So before cloning, give each local oeig-io repo
# its current name. Only names missing from the org listing are looked up, so
# this costs an API call per renamed or deleted repo, not per repo.
#
# Nothing is deleted: a stale duplicate is moved to a sibling attic outside the
# workspace (gitignored files such as .env survive), and one carrying local
# work is left in place and reported.
ATTIC="${GIT_UTILS_ATTIC:-$(dirname "$PWD")/$(basename "$PWD")-attic}"
SELF_REPO=$(basename "$SCRIPT_DIR")

declare -A IS_REMOTE=()
for repo in "${REMOTE_REPOS[@]}"; do
    IS_REMOTE[$repo]=1
done

# Print why DIR holds work that exists nowhere else; fail when it holds none.
local_work() {
    local dir="$1" n
    if [ -n "$(git -C "$dir" status --porcelain)" ]; then
        echo "uncommitted or untracked files"; return 0
    fi
    n=$(git -C "$dir" rev-list --count --branches --not --remotes 2>/dev/null)
    if [ "${n:-0}" -gt 0 ]; then
        echo "${n} unpushed commit(s)"; return 0
    fi
    if [ -n "$(git -C "$dir" stash list 2>/dev/null)" ]; then
        echo "stashed changes"; return 0
    fi
    return 1
}

# Point origin at NEW, keeping the URL's protocol and .git suffix.
repoint_origin() {
    local dir="$1" new="$2" url suffix=""
    url=$(git -C "$dir" remote get-url origin)
    case "$url" in *.git) suffix=".git" ;; esac
    git -C "$dir" remote set-url origin "${url%/*}/${new}${suffix}"
}

# Give DIR (a clone of a repo now called CURRENT) its current name.
relocate_repo() {
    local dir="$1" current="$2" why dest

    if [ "$dir" = "$SELF_REPO" ]; then
        issue "$dir" "renamed upstream to ${current}; rename this directory by hand (it holds the running script)"
        return
    fi

    if [ ! -e "$current" ]; then
        mv "$dir" "$current"
        repoint_origin "$current" "$current"
        # Linked worktrees record the main repo's absolute path; repair
        # re-points them at the new location.
        git -C "$current" worktree repair >/dev/null 2>&1 || true
        echo "Moved ${dir} -> ${current} (renamed upstream)"
        note "$current" "renamed upstream from ${dir}; moved the clone"
    elif [ -d "$current/.git" ]; then
        if why=$(local_work "$dir"); then
            issue "$dir" "stale copy of renamed ${current}, holding ${why}; save that work, then move ${dir} out of the workspace"
            return
        fi
        mkdir -p "$ATTIC"
        dest="${ATTIC}/${dir}-$(date +%Y%m%d-%H%M%S)"
        mv "$dir" "$dest"
        git -C "$dest" worktree repair >/dev/null 2>&1 || true
        echo "Set aside ${dir} -> ${dest} (stale copy of ${current})"
        note "$dir" "stale copy of renamed ${current}; set aside to ${dest} (delete when sure)"
    else
        issue "$dir" "renamed upstream to ${current}, but ${current} exists and is not a git repo"
    fi
}

echo "${COLOR_INFO}${DELIMITER} Checking for renamed repos ${DELIMITER}${COLOR_RESET}"
mapfile -t LOCAL_REPOS < <(git_repo_dirs)
for dir in "${LOCAL_REPOS[@]}"; do
    slug=$(origin_slug "$dir")
    [ "${slug%%/*}" = "$EXPECTED_ORG" ] || continue
    name=${slug#*/}

    if [ -n "${IS_REMOTE[$name]:-}" ]; then
        current=$name
    elif ! current=$(gh api "repos/${EXPECTED_ORG}/${name}" --jq .name 2>/dev/null) || [ -z "$current" ]; then
        note "$dir" "no longer in ${EXPECTED_ORG} (deleted, or your access was removed)"
        continue
    fi

    # Directory and origin both current — the common case.
    [ "$dir" = "$current" ] && [ "$name" = "$current" ] && continue
    # A case-only rename (WI-META -> wi-meta) on a case-insensitive
    # filesystem (macOS) names the same directory: nothing to move. On a
    # case-sensitive one it is an ordinary rename — skipping it there lets
    # the clone pass add the new spelling beside the old.
    if [ "$dir" != "$current" ] && [ "$dir" -ef "$current" ]; then
        [ "$name" != "$current" ] && repoint_origin "$dir" "$current"
        continue
    fi

    if [ "$dir" = "$current" ]; then
        # Directory already renamed by hand; only origin is stale.
        repoint_origin "$dir" "$current"
        note "$dir" "origin pointed at old name ${name}; updated"
    else
        relocate_repo "$dir" "$current"
    fi
done

# Find and clone missing repos. Test for a real repo rather than a directory of
# the same name: a plain directory would otherwise silently suppress the clone
# and never be seen by the pull pass.
CLONED=0
CLONE_FAILED=0
for repo in "${REMOTE_REPOS[@]}"; do
    if [ ! -d "$repo/.git" ]; then
        echo "${COLOR_INFO}${DELIMITER} Cloning $repo ${DELIMITER}${COLOR_RESET}"
        if gh repo clone "oeig-io/$repo"; then
            CLONED=$((CLONED + 1))
        else
            CLONE_FAILED=$((CLONE_FAILED + 1))
            issue "$repo" "clone failed"
        fi
    fi
done

if [ "$CLONED" -eq 0 ] && [ "$CLONE_FAILED" -eq 0 ]; then
    echo "${COLOR_SUCCESS}All repos already present locally${COLOR_RESET}"
elif [ "$CLONE_FAILED" -eq 0 ]; then
    echo "${COLOR_SUCCESS}Cloned $CLONED missing repositories${COLOR_RESET}"
else
    echo "${COLOR_WARNING}Cloned $CLONED of $((CLONED + CLONE_FAILED)) missing repositories${COLOR_RESET}"
fi

echo ""

# Called, not exec'd: exec replaces this process image and would drop the EXIT
# trap that removes $ISSUE_LOG. A plain call keeps the cleanup and still lets the
# pull pass's exit status become this script's.
"${SCRIPT_DIR}/git-pull-all.sh"
