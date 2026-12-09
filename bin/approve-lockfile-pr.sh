#!/usr/bin/env bash

set -eu -o pipefail

author=${1:-"app/dependabot"}
label=${2:-""}

gh_command="gh pr list --author \"$author\" --json headRefName"
if [ -n "$label" ]; then
    gh_command="$gh_command --label \"$label\""
fi

# Select branch with fzf
branch=$(eval "$gh_command" | jq -r '.[].headRefName' | fzf)

if [ -z "$branch" ]; then
    echo "No branch selected. Exiting."
    exit 1
fi

# Merged functionality from approve-lockfile-pr.sh
remote="origin"

gh pr view "$branch"
# UNKNOWN means GitHub hasn't computed it yet; only a known conflict blocks.
read -r mergeable pr_author < <(gh pr view "$branch" --json mergeable,author -q '"\(.mergeable) \(.author.login)"')
if [[ $mergeable == "CONFLICTING" ]]; then
    if [[ $pr_author != *dependabot* ]]; then
        echo "PR has merge conflicts. Rebase it first."
        exit 1
    fi
    input=n
    read -n 1 -t 30 -s -r -p "PR has merge conflicts. Ask dependabot to rebase it? [y/N] " input || true
    echo
    if [[ $input == [yY] ]]; then
        dependabot-rebase.sh "$branch"
        echo "Rebase requested. Re-run once dependabot has pushed."
    fi
    exit 1
fi
if ! gh pr checks "$branch"; then
    read -n 1 -s -r -p "Checks failed. Press any key to continue or Ctrl-C to abort." _
    echo
fi

# Check if main branch exists, otherwise use master
if git show-ref --verify --quiet refs/heads/main; then
    base_branch="main"
else
    base_branch="master"
fi

# Fetch only the specific branches we need for diffing
echo "Fetching branches for comparison..."
git fetch origin "$base_branch" "$branch"

script=diff-lockfiles

# Check if diff-lockfiles command exists
is there $script || {
    echo "Error: $script command not found. Please install it first."
    exit 1
}

echo "Using $script $($script --version)"

# diff-lockfiles >= 1.3.0 prints nothing when no lockfile changed.
# Diff from the merge base so an unrebased PR doesn't pick up base-branch changes.
from=$(git merge-base "$remote/$base_branch" "$remote/$branch")
changed=$(git diff --name-only "$from" "$remote/$branch")
has_lockfile=false
if grep -qE '(package-lock\.json|pnpm-lock\.yaml)$' <<<"$changed"; then
    has_lockfile=true
fi

if $has_lockfile; then
    $script \
        --format table \
        --color \
        "$from" "$remote/$branch"
else
    echo "No package-lock.json or pnpm-lock.yaml changes between $remote/$base_branch and $remote/$branch."
fi

if ! read -n 1 -t 30 -s -r -p "Approve PR? Press y to continue, r to rebase, n to exit." input; then
    echo
    echo "Timed out waiting for input. Exiting."
    exit 1
fi

if [[ $input == "y" ]]; then
    # e.g. github_actions PRs have no lockfile to summarize.
    if $has_lockfile; then
        file=$(mktemp)
        $script \
            --format markdown \
            "$from" "$remote/$branch" >"$file"
        gh pr review --approve "$branch" -F "$file"
    else
        gh pr review --approve "$branch"
    fi
    gh pr merge --merge --delete-branch "$branch" || gh pr merge "$branch" --auto
elif [[ $input == "r" ]]; then
    dependabot-rebase.sh "$branch"
else
    echo "Input was neither y nor r. Exiting."
fi
