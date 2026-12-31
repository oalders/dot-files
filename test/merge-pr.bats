#!/usr/bin/env bats

load 'helpers.bash'

setup() {
    setup_sandbox
    # #1109: run merge-pr from STUB_DIR so it finds the stub killer, not the
    # real one, which could signal the agent session running these tests.
    ln -s "$BIN_DIR/merge-pr" "$BIN_DIR/docker-teardown" "$STUB_DIR/"
    MERGE_PR="$STUB_DIR/merge-pr"
    stub_command kill-worktree-procs \
        'printf "%s\n" "$*" >>"$BATS_TEST_TMPDIR/kill-worktree-procs.args"'
    stub_command gh-sweep-in-progress \
        'printf "%s\n" "$*" >"$BATS_TEST_TMPDIR/sweep-ran"; cat "$BATS_TEST_TMPDIR/sweep-stderr" >&2 2>/dev/null; [[ ! -e "$BATS_TEST_TMPDIR/sweep-fails" ]] || exit 3'
    export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
    # Stop git from walking past BATS_TEST_TMPDIR's parent. Without
    # this, when the developer's TMPDIR sits inside a git repo, tests
    # that expect "no surrounding repo" silently inherit the outer
    # one. See test "pre-flight: refuses when not in a git work tree".
    export GIT_CEILING_DIRECTORIES
    GIT_CEILING_DIRECTORIES="$(dirname "$BATS_TEST_TMPDIR")"
    # Stub docker so the docker-teardown step is hermetic: every query returns
    # empty, so it finds no worktree-owned containers regardless of host state.
    stub_command docker 'exit 0'
    export MERGE_PR_POLL_INTERVAL=0
}

@test "merge-pr -h prints usage and exits 0" {
    run "$MERGE_PR" -h
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage: merge-pr"* ]]
}

@test "merge-pr --help prints usage and exits 0" {
    run "$MERGE_PR" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage: merge-pr"* ]]
}

@test "merge-pr --auto refuses with exit 2" {
    run "$MERGE_PR" --auto
    [ "$status" -eq 2 ]
    [[ "$output" == *"refusing --auto"* ]]
}

@test "merge-pr --auto-merge refuses with exit 2" {
    run "$MERGE_PR" --auto-merge
    [ "$status" -eq 2 ]
    [[ "$output" == *"refusing --auto-merge"* ]]
}

@test "merge-pr --auto refuses even when -f is also given" {
    run "$MERGE_PR" -f --auto
    [ "$status" -eq 2 ]
    [[ "$output" == *"refusing --auto"* ]]
}

@test "pre-flight: refuses when not in a git work tree" {
    cd "$BATS_TEST_TMPDIR"
    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"not inside a git work tree"* ]]
}

@test "pre-flight: refuses when branch has no upstream" {
    setup_git_repo
    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"has no upstream"* ]]
}

# #935: when @{u} fails but the branch IS on origin (only the local tracking
# config is wrong), don't misdiagnose it as "push first" — and don't prompt.
# The repair is self-healing: closed stdin stands in for a non-interactive run
# (cron, a pipe), where the old prompt aborted. Reaching PR lookup (which the
# gh stub fails) proves the pre-flight passed on the repaired tracking.
@test "pre-flight: misconfigured tracking self-heals instead of saying 'push first'" {
    setup_git_repo
    setup_upstream
    break_tracking_config
    stub_command gh 'exit 1'
    run "$MERGE_PR" </dev/null
    [ "$status" -eq 1 ]
    [[ "$output" != *"push first"* ]]
    [[ "$output" == *"is on origin"* ]]
    [[ "$output" == *"--set-upstream-to=origin/main"* ]]
    [[ "$output" == *"no PR found"* ]]
    [[ "$output" != *"[y/N]"* ]]
    [[ "$output" != *"aborted"* ]]
    run git config "branch.main.remote"
    [[ "$output" == "origin" ]]
}

# The branch is on origin but this clone has no refs/remotes/origin/<branch>
# (pushed from elsewhere, or the tracking ref was pruned). --set-upstream-to
# alone fails there with "the requested upstream branch does not exist", so
# the repair has to fetch the ref first.
@test "pre-flight: tracking repair works with no local remote-tracking ref" {
    setup_git_repo
    setup_upstream
    git checkout -q -b feature
    git push -q origin feature
    git branch -q -D -r origin/feature
    git config --unset branch.feature.remote || true
    git config --unset branch.feature.merge || true
    stub_command gh 'exit 1'
    run "$MERGE_PR" </dev/null
    # Reaching PR lookup (which the gh stub fails) proves the repair worked.
    [ "$status" -eq 1 ]
    [[ "$output" == *"no PR found"* ]]
    run git rev-parse --abbrev-ref --symbolic-full-name '@{u}'
    [ "$status" -eq 0 ]
    [[ "$output" == "origin/feature" ]]
}

# A genuinely unpushed branch whose name is a path suffix of an existing
# remote branch (e.g. local "foo" vs remote "feature/foo") must still get
# "push first", not the repair prompt. Guards against ls-remote tail-match.
@test "pre-flight: unpushed branch sharing a suffix with a remote branch says 'push first'" {
    setup_git_repo
    setup_upstream
    git checkout -q -b feature/foo
    git push -q -u origin feature/foo
    git checkout -q -b foo main
    run "$MERGE_PR" </dev/null
    [ "$status" -eq 1 ]
    [[ "$output" == *"push first"* ]]
    [[ "$output" != *"is on origin"* ]]
}

@test "pre-flight: refuses when branch has unpushed commits" {
    setup_git_repo
    setup_upstream
    git -c commit.gpgsign=false commit -q --allow-empty -m "extra"
    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"unpushed commit"* ]]
}

# #1007: a stale refs/remotes/origin/<branch> made already-pushed commits look
# unpushed. Push a second commit (B) so origin and HEAD agree at B, then rewind
# the tracking ref to the earlier SHA (A) — exactly the phantom count. The
# pre-flight now refreshes the ref (offline, against the local bare origin)
# before counting, so it must NOT report "unpushed commit(s)" and must proceed
# past the pre-flight to the gh-stub PR-lookup failure.
@test "pre-flight: stale tracking ref does not block an already-pushed branch" {
    setup_git_repo
    setup_upstream
    local a
    a=$(git rev-parse HEAD)
    git -c commit.gpgsign=false commit -q --allow-empty -m "B"
    git push -q origin HEAD
    # Rewind the local tracking ref to A while origin/HEAD are both at B.
    git update-ref "refs/remotes/origin/main" "$a"
    stub_command gh 'exit 1'
    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" != *"unpushed commit"* ]]
    [[ "$output" == *"no PR found"* ]]
}

# #1007: the refresh fetch is non-fatal. Point origin at a nonexistent repo so
# the fetch fails; under `set -e` a bare fetch would abort the script, but the
# guarded form must warn and continue past the pre-flight (reaching the gh-stub
# PR-lookup failure) rather than aborting.
@test "pre-flight: refresh fetch failure warns but is non-fatal" {
    setup_git_repo
    setup_upstream
    # Unreachable remote: @{u} still resolves locally, but the fetch fails.
    git remote set-url origin "$BATS_TEST_TMPDIR/nonexistent.git"
    stub_command gh 'exit 1'
    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"could not refresh 'origin/main'"* ]]
    [[ "$output" == *"no PR found"* ]]
}

@test "pre-flight: refuses on detached HEAD" {
    setup_git_repo
    setup_upstream
    git checkout -q --detach HEAD
    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"detached HEAD"* ]]
}

# Helper: set up a git repo with upstream so pre-flight passes.
_ready_repo() {
    setup_git_repo
    setup_upstream
}

@test "pr lookup: refuses when gh pr view fails" {
    _ready_repo
    stub_command gh 'exit 1'
    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"no PR found for branch 'main'"* ]]
}

@test "pr lookup: refuses when current branch is the PR's base" {
    _ready_repo
    stub_command gh 'printf "OPEN\tmain\n"'
    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"refusing to merge from base branch 'main'"* ]]
}

@test "pr state: refuses CLOSED state" {
    _ready_repo
    git checkout -q -b feature
    git push -q -u origin feature
    stub_command gh 'printf "CLOSED\tmain\n"'
    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"refusing to act on PR in state 'CLOSED'"* ]]
}

# Cleanup path. A MERGED PR skips the actual merge and goes straight to
# worktree removal. tmux is stubbed inert so session resolution (which
# runs under `set -e`) doesn't abort the script.
@test "cleanup: removes a clean worktree containing a submodule" {
    _ready_repo
    setup_feature_worktree --with-submodule
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'printf "MERGED\tmain\n"'

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

# A worktree *of* a submodule lives under the superproject's
# .git/modules/<name>, so `git rev-parse --git-common-dir` points there.
# Teardown must resolve the submodule's own main working tree (via
# core.worktree), not `git_common_dir/..` (which is .git/modules — not a
# working tree at all), or `git worktree remove` aborts with "is not a
# working tree" and the worktree is stranded.
@test "cleanup: removes a clean worktree of a submodule" {
    setup_submodule_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'printf "MERGED\tmain\n"'

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$SUBMODULE_MAIN" branch --list feature
    [ -z "$output" ]
}

@test "cleanup: passes the worktree path to kill-worktree-procs" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'printf "MERGED\tmain\n"'
    # Resolve before the run removes it (macOS /var -> /private/var).
    expected="$(cd "$WORKTREE_DIR" && pwd -P)"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [ "$(cat "$BATS_TEST_TMPDIR/kill-worktree-procs.args")" = "$expected" ]
}

@test "cleanup: removes a clean worktree without submodules" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'printf "MERGED\tmain\n"'

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

# A MERGED PR whose remote branch was auto-deleted (delete_branch_on_merge)
# has no resolvable upstream. Plain merge-pr must still tear it down — not bail
# "push first" — because `gh pr merge` never runs for a MERGED PR.
@test "cleanup: MERGED PR with no upstream tears down without 'push first'" {
    _ready_repo
    setup_feature_worktree
    # Simulate the auto-deleted remote branch: drop origin's ref (this also
    # removes the local origin/feature tracking ref, so `@{u}` no longer
    # resolves) and clear the tracking config for good measure.
    git -C "$REPO_DIR" push -q origin --delete feature
    git -C "$WORKTREE_DIR" branch --unset-upstream
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'printf "MERGED\tmain\n"'

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"PR already MERGED"* ]]
    [[ "$output" != *"push first"* ]]
    [[ "$output" != *"has no upstream"* ]]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

@test "pre-flight: refuses a dirty worktree without --force" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'printf "MERGED\tmain\n"'
    echo "dirty" >>file

    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"uncommitted changes"* ]]
    [ -d "$WORKTREE_DIR" ]
}

# Uncommitted work inside a submodule must count as dirty, even when the
# repo configures diff.ignoreSubmodules to hide it from a plain status.
@test "pre-flight: refuses a dirty submodule despite diff.ignoreSubmodules=all" {
    _ready_repo
    setup_feature_worktree --with-submodule
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'printf "MERGED\tmain\n"'
    git config diff.ignoreSubmodules all
    echo "dirty" >>sub/subfile

    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"uncommitted changes"* ]]
    [ -d "$WORKTREE_DIR" ]
}

@test "pre-flight: refuses a dirty submodule despite a per-submodule ignore=all" {
    _ready_repo
    setup_feature_worktree --with-submodule
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'printf "MERGED\tmain\n"'
    git config submodule.sub.ignore all
    echo "dirty" >>sub/subfile

    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"uncommitted changes"* ]]
    [ -d "$WORKTREE_DIR" ]
}

# #940: a dirty worktree must bail *before* the merge runs, not after.
# The gh stub distinguishes `pr view` (state lookup) from `pr merge`
# (the actual merge), recording a marker file iff merge was invoked.
@test "pre-flight: dirty worktree bails before merging an OPEN PR" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    merge) : >"$BATS_TEST_TMPDIR/merge-was-called" ;;
esac
'
    echo "dirty" >>file

    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"uncommitted changes"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ -d "$WORKTREE_DIR" ]
}

@test "pre-flight: --force merges and cleans up a dirty worktree" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    graphql) printf "MERGED|false||false|SUCCESS|||u\n" ;;
    merge) : >"$BATS_TEST_TMPDIR/merge-was-called" ;;
esac
'
    echo "dirty" >>file

    run "$MERGE_PR" --force
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "cleanup: --force removes a worktree with a dirty submodule" {
    _ready_repo
    setup_feature_worktree --with-submodule
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'printf "MERGED\tmain\n"'
    echo "dirty" >>sub/subfile

    run "$MERGE_PR" --force
    [ "$status" -eq 0 ]
    [ ! -d "$WORKTREE_DIR" ]
}

# #950: --close tears down a PR without merging. The gh stub distinguishes
# `pr view` (state lookup) from `pr close`/`pr merge`, recording a marker
# file for whichever action runs. An OPEN PR must invoke `gh pr close`, never
# `gh pr merge`, then run the full teardown including remote-branch deletion.
@test "close: --close on an OPEN PR closes, cleans up, and deletes the remote branch" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
    merge) : >"$BATS_TEST_TMPDIR/merge-was-called" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
    # cwd was the now-removed worktree; ls-remote needs a valid cwd.
    cd "$REPO_DIR"
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [ -z "$output" ]
}

# #982: `gh pr close` has no implicit current-branch detection (its positional
# PR arg is required), so a bare `merge-pr --close` must pass the branch name
# explicitly. Without it, `gh pr close` errors and teardown never runs. The
# stub records its positional arg ($3, after `pr close`) so we can assert it.
@test "close: --close passes the branch name to gh pr close" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    close) printf "%s" "$3" >"$BATS_TEST_TMPDIR/close-arg" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [ "$(cat "$BATS_TEST_TMPDIR/close-arg")" = "feature" ]
}

# An already-CLOSED PR skips the close call but still runs full teardown.
@test "close: --close on a CLOSED PR skips close and still tears down" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "CLOSED\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
    # cwd was the now-removed worktree; ls-remote needs a valid cwd.
    cd "$REPO_DIR"
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [ -z "$output" ]
}

# Close mode abandons the branch, so an unpushed commit must NOT bail the
# pre-flight (contrast the merge-mode "unpushed commits" test above).
@test "close: --close skips the unpushed-commit pre-flight" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    git -c commit.gpgsign=false commit -q --allow-empty -m "extra unpushed"
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
}

# `gh pr close` on a MERGED PR is nonsensical, but the teardown isn't: skip
# the close call, say so, and run full cleanup (mirrors the CLOSED test above
# and merge mode's already-MERGED path).
@test "close: --close on a MERGED PR skips close and still tears down" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "MERGED\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [[ "$output" == *"already MERGED — closing is a no-op"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

# Extra pass-through args have no consumer on the MERGED path (there's no
# `gh pr close` call to take them); they must be ignored, not refused.
@test "close: --close on a MERGED PR ignores extra gh args" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "MERGED\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --close --comment "wontfix"
    [ "$status" -eq 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
}

# #1020: close mode deletes origin/<branch> only when it holds no commits we
# lack. A branch name recreated on origin with commits HEAD never saw still
# resolves the old PR, so deleting it would drop those commits. The guard must
# warn, skip the delete, and still finish local teardown.
@test "close: --close leaves origin/<branch> alone when it has commits not in HEAD" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'
    # Recreate origin/feature at a commit HEAD does not contain, then rewind
    # HEAD back so origin is ahead of (and divergent from) the local branch.
    git -c commit.gpgsign=false commit -q --allow-empty -m "origin-only recreate"
    local recreated
    recreated="$(git rev-parse HEAD)"
    git push -q -f origin feature
    git reset -q --hard HEAD~1

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [[ "$output" == *"is not a known ancestor of HEAD"* ]]
    [ -e "$BATS_TEST_TMPDIR/close-was-called" ]
    # Local teardown still ran ...
    [ ! -d "$WORKTREE_DIR" ]
    # ... but the remote branch survives, untouched.
    cd "$REPO_DIR"
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [[ "$output" == "$recreated"$'\t'refs/heads/feature ]]
}

# #1020, exit-128 path: the real scenario is origin/<branch> carrying commits
# this clone never fetched, so `merge-base --is-ancestor` errors on the unknown
# object rather than returning "not an ancestor". A second clone pushes the
# foreign commit so it stays out of the main repo's object store. The guard
# must treat "can't resolve the object" the same as divergence: warn and skip.
@test "close: --close leaves origin/<branch> alone when its commits were never fetched" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'
    # Push a commit to origin/feature from a separate clone; the main repo never
    # fetches it, so its object is absent locally.
    git clone -q "$UPSTREAM_DIR" "$BATS_TEST_TMPDIR/other"
    git -C "$BATS_TEST_TMPDIR/other" config user.email "test@example.com"
    git -C "$BATS_TEST_TMPDIR/other" config user.name "Test"
    git -C "$BATS_TEST_TMPDIR/other" checkout -q feature
    git -C "$BATS_TEST_TMPDIR/other" -c commit.gpgsign=false commit -q --allow-empty -m "foreign commit"
    git -C "$BATS_TEST_TMPDIR/other" push -q origin feature
    local foreign
    foreign="$(git -C "$BATS_TEST_TMPDIR/other" rev-parse HEAD)"

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [[ "$output" == *"is not a known ancestor of HEAD"* ]]
    [ -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
    cd "$REPO_DIR"
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [[ "$output" == "$foreign"$'\t'refs/heads/feature ]]
}

# #1020: the guard is an ancestry test, not equality. Close mode tolerates
# unpushed local commits (local ahead of remote is normal), so a remote that is
# an ancestor of HEAD must still be deleted.
@test "close: --close still deletes origin/<branch> when local is ahead of remote" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'
    git -c commit.gpgsign=false commit -q --allow-empty -m "extra unpushed"

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
    cd "$REPO_DIR"
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [ -z "$output" ]
}

# The delete must be bound to the SHA the ancestry check validated, via
# --force-with-lease, so a ref that moves in the ls-remote->delete gap is
# rejected server-side instead of blindly deleted. Wrap `git` to record the
# (single) push's arguments — delegating every other call to the real git — and
# assert the lease names refs/heads/feature at exactly the SHA origin held at
# check time. Guards the lease wiring against silent removal.
@test "close: --close binds the remote delete to the checked SHA with --force-with-lease" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    # Capture origin's feature SHA (== worktree HEAD) with the real git, before
    # the wrapper is installed, so this lookup isn't itself recorded.
    local expected_sha real_git
    expected_sha=$(git rev-parse HEAD)
    real_git=$(command -v git)
    # Wrapper: record only the (single) push in close mode — the remote delete —
    # then hand off to the real git so behavior is otherwise unchanged.
    stub_command git "
if [ \"\$1\" = push ]; then
    printf '%s\n' \"\$*\" >\"\$BATS_TEST_TMPDIR/push-args\"
fi
exec $real_git \"\$@\"
"
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/push-args" ]
    # Order-independent: assert the lease value and the delete flag, not their
    # positions (the arg order around --delete is an implementation detail).
    [[ "$(cat "$BATS_TEST_TMPDIR/push-args")" == *"--force-with-lease=refs/heads/feature:$expected_sha"* ]]
    [[ "$(cat "$BATS_TEST_TMPDIR/push-args")" == *"--delete"* ]]
    # The lease matched (no concurrent move), so the delete still went through.
    cd "$REPO_DIR"
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [ -z "$output" ]
}

# delete_branch_on_merge normally removes the remote branch before we get
# here, making the close-mode delete a silent no-op. Simulate that repo by
# deleting origin/feature first: teardown must still exit 0 without warning.
@test "close: --close on a MERGED PR is silent when the remote branch is gone" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    git push -q origin --delete feature
    stub_command gh '
case "$2" in
    view) printf "MERGED\tmain\n" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [[ "$output" != *"could not delete remote branch"* ]]
    [[ "$output" != *"warning"* ]]
    [ ! -d "$WORKTREE_DIR" ]
}

# With delete_branch_on_merge off the merged branch is still on origin; close
# mode's explicit delete is the cleanup --close promises, so it must run.
@test "close: --close on a MERGED PR deletes a lingering remote branch" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "MERGED\tmain\n" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    cd "$REPO_DIR"
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [ -z "$output" ]
}

# Remote-branch deletion is tolerant: an already-gone branch still exits 0
# and completes local cleanup. Delete origin/feature before running.
@test "close: --close tolerates an already-deleted remote branch" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    git push -q origin --delete feature
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

# A branch that was NEVER pushed to origin must close and clean up silently:
# close mode skips the upstream pre-flight, and the remote-branch deletion is
# guarded by ls-remote, so the missing remote ref is normal — no warning.
@test "close: --close on a never-pushed branch is silent about the remote branch" {
    _ready_repo
    # Build the worktree by hand (unlike setup_feature_worktree, which pushes):
    # branch "feature" exists locally only, never on origin.
    WORKTREE_DIR="$BATS_TEST_TMPDIR/feature-wt"
    git worktree add -q "$WORKTREE_DIR" -b feature
    cd "$WORKTREE_DIR"
    git config user.email "test@example.com"
    git config user.name "Test"
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
    # The never-pushed path must not warn about a missing remote branch.
    # Check $output here, before the branch-list `run` clobbers it.
    [[ "$output" != *"could not delete remote branch"* ]]
    [[ "$output" != *"warning"* ]]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

# #966: when merge-pr is run from the MAIN working tree (not a linked
# worktree), it must still merge and clean up the branch, but skip the
# worktree-removal step instead of emitting a `fatal:` + failure message.
# Build the scenario by checking out "feature" directly in the main repo
# (no `git worktree add`), so worktree_path == main_repo inside the script.
@test "main tree: merges, deletes branch, switches to base, skips worktree removal" {
    _ready_repo
    # _ready_repo leaves cwd in REPO_DIR; make that explicit so the test runs
    # from the main working tree (not a linked worktree) regardless of helper
    # changes.
    cd "$REPO_DIR"
    git checkout -q -b feature
    git push -q -u origin feature
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    graphql) printf "MERGED|false||false|SUCCESS|||u\n" ;;
    merge) : >"$BATS_TEST_TMPDIR/merge-was-called" ;;
esac
'

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    # No worktree-removal attempt: no fatal, no failure message.
    [[ "$output" != *"fatal"* ]]
    [[ "$output" != *"failed to remove worktree"* ]]
    [[ "$output" == *"main working tree"* ]]
    # The main checkout still exists, the branch is gone, and HEAD is on base.
    [ -d "$REPO_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
    run git -C "$REPO_DIR" rev-parse --abbrev-ref HEAD
    [[ "$output" == "main" ]]
}

@test "main tree: merges with an untracked .nono/ and keeps it" {
    _ready_repo
    cd "$REPO_DIR"
    git checkout -q -b feature
    git push -q -u origin feature
    unset TMUX
    stub_command tmux 'exit 0'
    _queue_stub 'OPEN|false||false|SUCCESS|||u' 'MERGED|false||false|SUCCESS|||u'
    mkdir .nono
    echo '{}' >.nono/profile.json

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ -e "$REPO_DIR/.nono/profile.json" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

# Main-tree + --close: closes the PR, deletes the remote branch, and cleans up
# locally without attempting (and failing) to remove the main working tree.
@test "main tree: --close cleans up and deletes the remote branch, no worktree removal" {
    _ready_repo
    cd "$REPO_DIR"
    git checkout -q -b feature
    git push -q -u origin feature
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
    merge) : >"$BATS_TEST_TMPDIR/merge-was-called" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [[ "$output" != *"fatal"* ]]
    [ -d "$REPO_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
    # cwd is still REPO_DIR (the main tree is never removed), so ls-remote
    # against the upstream resolves fine without a cd.
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [ -z "$output" ]
}

# The exact #966 scenario: `gh pr merge -d` already switched to base and
# deleted the local branch before merge-pr's cleanup runs. The main-tree
# path must tolerate the already-gone branch and still exit 0 cleanly.
@test "main tree: tolerates a branch already switched-off and deleted by gh -d" {
    _ready_repo
    cd "$REPO_DIR"
    git checkout -q -b feature
    git push -q -u origin feature
    unset TMUX
    stub_command tmux 'exit 0'
    # Mimic `gh pr merge -d`: on merge, switch to main and delete the branch,
    # exactly as gh's --delete-branch would, before merge-pr cleans up.
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    graphql) printf "MERGED|false||false|SUCCESS|||u\n" ;;
    merge) git switch -q main && git branch -D feature ;;
esac
'

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" != *"fatal"* ]]
    [[ "$output" != *"failed to remove worktree"* ]]
    [ -d "$REPO_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

# Main tree, switch failure: if the PR base has no local branch and no
# origin/<base> for git to DWIM from, the post-merge `git switch` fails. The
# script must report it clearly and exit non-zero rather than aborting with a
# bare git error — and must leave the (already-merged) branch in place.
@test "main tree: reports cleanly when it cannot switch off the branch to the base" {
    _ready_repo
    cd "$REPO_DIR"
    git checkout -q -b feature
    git push -q -u origin feature
    unset TMUX
    stub_command tmux 'exit 0'
    # Base "ghost" exists neither locally nor on origin, so `git switch ghost`
    # cannot succeed.
    stub_command gh '
case "$2" in
    view) printf "OPEN\tghost\n" ;;
    graphql) printf "MERGED|false||false|SUCCESS|||u\n" ;;
    merge) : >"$BATS_TEST_TMPDIR/merge-was-called" ;;
esac
'

    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [ -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [[ "$output" == *"could not switch off 'feature' to base 'ghost'"* ]]
    # The branch survives (left for manual cleanup); main tree intact.
    [ -d "$REPO_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [[ "$output" == *"feature"* ]]
}

# --close with no PR at all (gh pr view fails) must still tear down the
# worktree, local branch, and tmux session — the branch is being abandoned,
# and a missing PR just means there's nothing to close. Contrast the
# merge-mode "no PR found" test above, which exits 1.
@test "close: --close with no PR still tears down the worktree" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) exit 1 ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [[ "$output" == *"no PR found"* ]]
    [[ "$output" == *"proceeding to cleanup"* ]]
    # No PR means nothing to close: `gh pr close` must not run.
    [ ! -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

# --close with no PR from the MAIN working tree: there's no linked worktree or
# tmux session to tear down, and deleting the checked-out branch would need a
# base we don't have. Report cleanly and leave the branch — never attempt (and
# fail) to remove the main working tree.
@test "main tree: --close with no PR reports nothing to tear down and leaves the branch" {
    _ready_repo
    cd "$REPO_DIR"
    git checkout -q -b feature
    git push -q -u origin feature
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) exit 1 ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [[ "$output" != *"fatal"* ]]
    [[ "$output" != *"failed to remove worktree"* ]]
    [[ "$output" == *"nothing to tear down"* ]]
    [ -d "$REPO_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [[ "$output" == *"feature"* ]]
}

@test "close: usage mentions --close" {
    run "$MERGE_PR" -h
    [ "$status" -eq 0 ]
    [[ "$output" == *"--close"* ]]
}

# --punt tears down the worktree but leaves the PR OPEN and origin/<branch>
# in place, for revisiting later. Distinct from --close: no gh action, no
# remote-branch delete.
@test "punt: --punt on an OPEN PR tears down but leaves PR and remote branch" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    merge) : >"$BATS_TEST_TMPDIR/merge-was-called" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --punt
    [ "$status" -eq 0 ]
    [[ "$output" == *"leaving PR OPEN (--punt)"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ ! -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
    cd "$REPO_DIR"
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [ -n "$output" ]
}

# --punt discards local state, so revisitable work must be on origin first:
# an unpushed commit blocks teardown (contrast --close, which skips this).
@test "punt: --punt refuses on unpushed commits" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    git -c commit.gpgsign=false commit -q --allow-empty -m "extra unpushed"
    stub_command gh 'printf "OPEN\tmain\n"'

    run "$MERGE_PR" --punt
    [ "$status" -eq 1 ]
    [[ "$output" == *"unpushed commit"* ]]
    [ -d "$WORKTREE_DIR" ]
}

# --punt and --close are mutually exclusive terminal modes. The refusal is a
# POST-LOOP check, so it catches both orderings; if it didn't, the remote-delete
# block (gated on close_mode alone) would delete origin/<branch> — the exact
# thing --punt promises to keep. Assert the remote survives.
@test "punt: --punt with --close refuses (both orders) and touches nothing" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh ': >"$BATS_TEST_TMPDIR/gh-was-called"'

    run "$MERGE_PR" --punt --close
    [ "$status" -eq 2 ]
    [[ "$output" == *"mutually exclusive"* ]]

    run "$MERGE_PR" --close --punt
    [ "$status" -eq 2 ]
    [[ "$output" == *"mutually exclusive"* ]]

    [ ! -e "$BATS_TEST_TMPDIR/gh-was-called" ]
    [ -d "$WORKTREE_DIR" ]
    cd "$REPO_DIR"
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [ -n "$output" ]
}

# --force still discards a dirty worktree during punt teardown (same as merge
# mode); the PR is still not acted on.
@test "punt: --punt --force tears down a dirty worktree, PR untouched" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    merge) : >"$BATS_TEST_TMPDIR/merge-was-called" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'
    echo "dirty" >>file

    run "$MERGE_PR" --punt --force
    [ "$status" -eq 0 ]
    [ ! -d "$WORKTREE_DIR" ]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ ! -e "$BATS_TEST_TMPDIR/close-was-called" ]
}

# --punt's premise is an OPEN PR to leave open. With no PR it exits 1 (the
# differentiator from --close, which proceeds on no PR).
@test "punt: --punt refuses when no PR exists" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'exit 1'

    run "$MERGE_PR" --punt
    [ "$status" -eq 1 ]
    [[ "$output" == *"no PR found"* ]]
    [ -d "$WORKTREE_DIR" ]
}

# On a MERGED PR --punt does not act on the PR (already terminal); it degrades
# to plain teardown, does not delete the remote branch, and its info line says
# "untouched", not "OPEN".
@test "punt: --punt on a MERGED PR tears down and leaves the remote branch" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "MERGED\tmain\n" ;;
    merge) : >"$BATS_TEST_TMPDIR/merge-was-called" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --punt
    [ "$status" -eq 0 ]
    [[ "$output" == *"untouched"* ]]
    [[ "$output" != *"leaving PR OPEN"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ ! -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
    cd "$REPO_DIR"
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [ -n "$output" ]
}

# On a CLOSED PR --punt likewise tears down without acting, leaving the remote.
@test "punt: --punt on a CLOSED PR tears down and leaves the remote branch" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'printf "CLOSED\tmain\n"'

    run "$MERGE_PR" --punt
    [ "$status" -eq 0 ]
    [[ "$output" == *"untouched"* ]]
    [ ! -d "$WORKTREE_DIR" ]
    cd "$REPO_DIR"
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [ -n "$output" ]
}

# The base-branch refusal still applies to --punt (tearing down the base
# branch's own worktree is nonsensical).
@test "punt: --punt refuses on the base branch" {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh 'printf "OPEN\tfeature\n"'

    run "$MERGE_PR" --punt
    [ "$status" -eq 1 ]
    [[ "$output" == *"refusing to merge from base branch 'feature'"* ]]
    [ -d "$WORKTREE_DIR" ]
}

# From the MAIN working tree (not a linked worktree), --punt switches to base,
# deletes the local branch, and skips worktree removal — while leaving the PR
# and origin/<branch> in place.
@test "punt: --punt from the main working tree deletes branch, keeps PR and remote" {
    _ready_repo
    cd "$REPO_DIR"
    git checkout -q -b feature
    git push -q -u origin feature
    unset TMUX
    stub_command tmux 'exit 0'
    stub_command gh '
case "$2" in
    view) printf "OPEN\tmain\n" ;;
    merge) : >"$BATS_TEST_TMPDIR/merge-was-called" ;;
    close) : >"$BATS_TEST_TMPDIR/close-was-called" ;;
esac
'

    run "$MERGE_PR" --punt
    [ "$status" -eq 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ ! -e "$BATS_TEST_TMPDIR/close-was-called" ]
    [[ "$output" != *"fatal"* ]]
    [[ "$output" == *"main working tree"* ]]
    [ -d "$REPO_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
    run git -C "$REPO_DIR" rev-parse --abbrev-ref HEAD
    [[ "$output" == "main" ]]
    run git ls-remote "$UPSTREAM_DIR" refs/heads/feature
    [ -n "$output" ]
}

@test "punt: usage mentions --punt" {
    run "$MERGE_PR" -h
    [ "$status" -eq 0 ]
    [[ "$output" == *"--punt"* ]]
}

# #1059: merge mode drops the "in progress" label from issues the PR closes.
# The stub answers the state lookup and the closingIssuesReferences query
# separately, serves per-issue labels from $LABELS_<n>, and logs each
# `gh issue edit` (args one per line) so we can assert on them.
_label_gh_stub() {
    local state=$1
    stub_command gh '
log="$BATS_TEST_TMPDIR/gh.log"
echo "$*" >>"$log"
[[ -e "$BATS_TEST_TMPDIR/gh-notice" ]] && echo "A new release of gh is available" >&2
case "$1 $2" in
    "pr view")
        if [[ "$*" == *closingIssuesReferences* ]]; then
            [[ -e "$BATS_TEST_TMPDIR/closing-fails" ]] && exit 1
            cat "$BATS_TEST_TMPDIR/closing" 2>/dev/null
        else
            printf "'"$state"'\tmain\n"
        fi
        ;;
    "issue view")
        n="${3##*/}"
        [[ -e "$BATS_TEST_TMPDIR/labels-$n-fails" ]] && { printf "HTTP 502\n\033[31mbad gateway\n" >&2; exit 1; }
        cat "$BATS_TEST_TMPDIR/labels-$n" 2>/dev/null
        ;;
    "issue edit")
        printf "%s\n" "$@" >>"$BATS_TEST_TMPDIR/edit.log"
        echo >>"$BATS_TEST_TMPDIR/edit.log"
        [[ -e "$BATS_TEST_TMPDIR/edit-fails" ]] && exit 1
        ;;
    "pr merge") : >"$BATS_TEST_TMPDIR/merge-was-called" ;;
    "api graphql") echo "MERGED|false||false|SUCCESS|||u" ;;
esac
exit 0
'
}

_label_setup() {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    _label_gh_stub "$1"
}

ISSUE1=https://github.com/o/r/issues/1
ISSUE2=https://github.com/o/r/issues/2

@test "labels: merging an OPEN PR removes 'in progress' from its closing issue" {
    _label_setup OPEN
    echo "$ISSUE1" >"$BATS_TEST_TMPDIR/closing"
    echo "in progress" >"$BATS_TEST_TMPDIR/labels-1"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [[ "$output" == *"merge-pr: removed 'in progress' label from $ISSUE1"* ]]
    run cat "$BATS_TEST_TMPDIR/edit.log"
    [ "$output" == "$(printf 'issue\nedit\n%s\n--remove-label\nin progress\n' "$ISSUE1")" ]
    [ "$(<"$BATS_TEST_TMPDIR/sweep-ran")" = "--max 50" ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "labels: matches case-insensitively and removes by exact name" {
    _label_setup OPEN
    echo "$ISSUE1" >"$BATS_TEST_TMPDIR/closing"
    echo "In Progress" >"$BATS_TEST_TMPDIR/labels-1"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"removed 'In Progress' label from $ISSUE1"* ]]
    grep -qx -- "In Progress" "$BATS_TEST_TMPDIR/edit.log"
}

@test "labels: an already-MERGED PR still removes the label" {
    _label_setup MERGED
    echo "$ISSUE1" >"$BATS_TEST_TMPDIR/closing"
    echo "in progress" >"$BATS_TEST_TMPDIR/labels-1"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"PR already MERGED"* ]]
    [[ "$output" == *"removed 'in progress' label from $ISSUE1"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ -e "$BATS_TEST_TMPDIR/sweep-ran" ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "labels: an issue without the label is not edited" {
    _label_setup OPEN
    echo "$ISSUE1" >"$BATS_TEST_TMPDIR/closing"
    # Real gh applies the jq filter, so a non-matching label yields nothing.
    : >"$BATS_TEST_TMPDIR/labels-1"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" != *"removed"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/edit.log" ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "labels: handles multiple closing issues" {
    _label_setup OPEN
    printf '%s\n%s\n' "$ISSUE1" "$ISSUE2" >"$BATS_TEST_TMPDIR/closing"
    echo "in progress" >"$BATS_TEST_TMPDIR/labels-1"
    echo "IN PROGRESS" >"$BATS_TEST_TMPDIR/labels-2"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"removed 'in progress' label from $ISSUE1"* ]]
    [[ "$output" == *"removed 'IN PROGRESS' label from $ISSUE2"* ]]
    grep -qx -- "$ISSUE1" "$BATS_TEST_TMPDIR/edit.log"
    grep -qx -- "$ISSUE2" "$BATS_TEST_TMPDIR/edit.log"
}

@test "labels: --close skips label cleanup" {
    _label_setup OPEN
    echo "$ISSUE1" >"$BATS_TEST_TMPDIR/closing"
    echo "in progress" >"$BATS_TEST_TMPDIR/labels-1"

    run "$MERGE_PR" --close
    [ "$status" -eq 0 ]
    run grep -c closingIssuesReferences "$BATS_TEST_TMPDIR/gh.log"
    [ "$output" = "0" ]
    [ ! -e "$BATS_TEST_TMPDIR/edit.log" ]
    [ ! -e "$BATS_TEST_TMPDIR/sweep-ran" ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "labels: --punt skips label cleanup" {
    _label_setup OPEN
    echo "$ISSUE1" >"$BATS_TEST_TMPDIR/closing"
    echo "in progress" >"$BATS_TEST_TMPDIR/labels-1"

    run "$MERGE_PR" --punt
    [ "$status" -eq 0 ]
    run grep -c closingIssuesReferences "$BATS_TEST_TMPDIR/gh.log"
    [ "$output" = "0" ]
    [ ! -e "$BATS_TEST_TMPDIR/edit.log" ]
    [ ! -e "$BATS_TEST_TMPDIR/sweep-ran" ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "labels: a failed label edit warns and teardown continues" {
    _label_setup OPEN
    echo "$ISSUE1" >"$BATS_TEST_TMPDIR/closing"
    echo "in progress" >"$BATS_TEST_TMPDIR/labels-1"
    : >"$BATS_TEST_TMPDIR/edit-fails"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"merge-pr: warning: could not remove 'in progress' label from $ISSUE1"* ]]
    grep -q "could not remove 'in progress' label from $ISSUE1" "$XDG_STATE_HOME/merge-pr.log"
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

@test "labels: a failed closing-issues lookup warns and teardown continues" {
    _label_setup OPEN
    : >"$BATS_TEST_TMPDIR/closing-fails"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"merge-pr: warning: could not list issues closed by this PR"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/edit.log" ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "labels: a failing sweep warns, is logged, and teardown continues" {
    _label_setup OPEN
    : >"$BATS_TEST_TMPDIR/sweep-fails"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"merge-pr: warning: gh-sweep-in-progress failed (exit 3)"* ]]
    grep -q "gh-sweep-in-progress failed (exit 3)" "$XDG_STATE_HOME/merge-pr.log"
    [ ! -d "$WORKTREE_DIR" ]
}

@test "labels: gh stderr on success does not leak into the url or label" {
    _label_setup OPEN
    echo "$ISSUE1" >"$BATS_TEST_TMPDIR/closing"
    echo "in progress" >"$BATS_TEST_TMPDIR/labels-1"
    : >"$BATS_TEST_TMPDIR/gh-notice"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    run cat "$BATS_TEST_TMPDIR/edit.log"
    [ "$output" == "$(printf 'issue\nedit\n%s\n--remove-label\nin progress\n' "$ISSUE1")" ]
}

@test "labels: a failed label read logs gh's error on one line and continues" {
    _label_setup OPEN
    printf '%s\n%s\n' "$ISSUE1" "$ISSUE2" >"$BATS_TEST_TMPDIR/closing"
    : >"$BATS_TEST_TMPDIR/labels-1-fails"
    echo "in progress" >"$BATS_TEST_TMPDIR/labels-2"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    grep -qx -- "$ISSUE2" "$BATS_TEST_TMPDIR/edit.log"
    run grep "could not read labels of $ISSUE1" "$XDG_STATE_HOME/merge-pr.log"
    [ "${#lines[@]}" -eq 1 ]
    [[ "$output" == *"HTTP 502 ?[31mbad gateway" ]]
}

@test "labels: sweeper stderr is logged" {
    _label_setup OPEN
    echo "gh-sweep-in-progress: warning: could not remove x" >"$BATS_TEST_TMPDIR/sweep-stderr"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"merge-pr: warning: gh-sweep-in-progress: warning: could not remove x"* ]]
    grep -q "gh-sweep-in-progress: warning: could not remove x" "$XDG_STATE_HOME/merge-pr.log"
}

@test "labels: an unusable TMPDIR still removes the label and tears down" {
    _label_setup OPEN
    echo "$ISSUE1" >"$BATS_TEST_TMPDIR/closing"
    echo "in progress" >"$BATS_TEST_TMPDIR/labels-1"

    TMPDIR="$BATS_TEST_TMPDIR/nonexistent" run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"removed 'in progress' label from $ISSUE1"* ]]
    [ -e "$BATS_TEST_TMPDIR/sweep-ran" ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "labels: a missing sweeper warns, is logged, and teardown continues" {
    _label_setup OPEN
    rm "$STUB_DIR/gh-sweep-in-progress"

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"merge-pr: warning: gh-sweep-in-progress not found"* ]]
    grep -q "gh-sweep-in-progress not found" "$XDG_STATE_HOME/merge-pr.log"
    [ ! -d "$WORKTREE_DIR" ]
}

# Merge queue / auto-merge wait. The stub answers each `gh api graphql` probe
# with the next line of $BATS_TEST_TMPDIR/probes (the last line repeats), in
# merge-pr's `state|in_queue|position|auto_merge|head_checks|removed_id|
# removed_reason|url` format. A FAIL line makes that probe exit 1, and a
# non-empty on-probe-<n> file is sourced on the n-th probe for side effects.
# `gh pr view` prints OPEN, main, #7, plus isDraft=true when a draft file
# exists and the call asks for isDraft. A merge-fails file makes `gh pr merge`
# exit 3. `gh pr view --json mergeable` prints the mergeable file, or exits 1
# if a mergeable-fails file exists.
# Usage: _queue_stub <probe-line>...   (one line per successive probe)
_queue_stub() {
    printf '%s\n' "$@" >"$BATS_TEST_TMPDIR/probes"
    stub_command gh '
echo "$*" >>"$BATS_TEST_TMPDIR/gh.log"
case "$1 $2" in
    "pr view")
        if [[ "$*" == *"--json mergeable"* ]]; then
            [[ -e "$BATS_TEST_TMPDIR/mergeable-fails" ]] && exit 1
            cat "$BATS_TEST_TMPDIR/mergeable"
        else
            if [[ -e "$BATS_TEST_TMPDIR/draft" && "$*" == *"--json "*isDraft*" -q "* ]]; then
                printf "OPEN\tmain\t7\ttrue\n"
            else
                printf "OPEN\tmain\t7\n"
            fi
        fi
        ;;
    "pr merge")
        if [[ -e "$BATS_TEST_TMPDIR/merge-fails" ]]; then
            echo "GraphQL: Pull Request is not mergeable (mergePullRequest)" >&2
            exit 3
        fi
        : >"$BATS_TEST_TMPDIR/merge-was-called"
        ;;
    "api graphql")
        n=$(( $(cat "$BATS_TEST_TMPDIR/probe-count" 2>/dev/null || echo 0) + 1 ))
        echo "$n" >"$BATS_TEST_TMPDIR/probe-count"
        [[ -s "$BATS_TEST_TMPDIR/on-probe-$n" ]] && . "$BATS_TEST_TMPDIR/on-probe-$n"
        line=$(sed -n "${n}p" "$BATS_TEST_TMPDIR/probes")
        [[ -z $line ]] && line=$(tail -n 1 "$BATS_TEST_TMPDIR/probes")
        [[ $line == FAIL ]] && exit 1
        echo "$line"
        ;;
esac
exit 0
'
}

# Linked-worktree fixture plus the queue stub.
_queue_setup() {
    _ready_repo
    setup_feature_worktree
    unset TMUX
    stub_command tmux 'exit 0'
    _queue_stub "$@"
}

# In each probe list below, the first line answers the pre-merge probe.
@test "queue: queued then merged tears down" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'OPEN|true|2|false|SUCCESS|||u' \
        'OPEN|true|1|false|SUCCESS|||u' 'MERGED|false||false|SUCCESS|||u'
    run "$MERGE_PR" -s
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [[ "$output" == *"PR queued — waiting for the merge queue (position 2)"* ]]
    [[ "$output" == *"still queued — position 1"* ]]
    [[ "$output" == *"PR merged — proceeding to cleanup"* ]]
    [ ! -d "$WORKTREE_DIR" ]
    run grep -c "json mergeable" "$BATS_TEST_TMPDIR/gh.log"
    [ "$output" = "0" ]
}

@test "queue: ejected PR tears nothing down and keeps labels" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'OPEN|true|1|false|SUCCESS|||u' \
        'OPEN|false||false|FAILURE|RFMQ_1|FAILED_CHECKS|https://x/pull/7'
    run "$MERGE_PR" -s
    [ "$status" -eq 1 ]
    [[ "$output" == *"PR was removed from the merge queue (FAILED_CHECKS) — nothing torn down"* ]]
    [[ "$output" == *"https://x/pull/7"* ]]
    [ -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -n "$output" ]
    # No label cleanup ran: no closing-issues lookup, no issue calls.
    run grep -E "closingIssuesReferences|^issue " "$BATS_TEST_TMPDIR/gh.log"
    [ "$status" -ne 0 ]
}

@test "queue: stale removal event is not an ejection" {
    _queue_setup 'OPEN|false||false|SUCCESS|RFMQ_old|FAILED_CHECKS|u' \
        'OPEN|true|1|false|SUCCESS|RFMQ_old|FAILED_CHECKS|u' \
        'MERGED|false||false|SUCCESS|RFMQ_old|FAILED_CHECKS|u'
    run "$MERGE_PR" -s
    [ "$status" -eq 0 ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "queue: PR closed during the wait tears nothing down" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'OPEN|true|1|false|SUCCESS|||u' \
        'CLOSED|false||false|SUCCESS|||u'
    run "$MERGE_PR" -s
    [ "$status" -eq 1 ]
    [[ "$output" == *"PR was closed while waiting — nothing torn down"* ]]
    [ -d "$WORKTREE_DIR" ]
}

@test "queue: main working tree waits before deleting the branch" {
    _ready_repo
    cd "$REPO_DIR"
    git checkout -q -b feature
    git push -q -u origin feature
    unset TMUX
    stub_command tmux 'exit 0'
    _queue_stub 'OPEN|false||false|SUCCESS|||u' 'OPEN|true|1|false|SUCCESS|||u' \
        'OPEN|false||false|FAILURE|RFMQ_1|FAILED_CHECKS|u'
    run "$MERGE_PR" -s
    [ "$status" -eq 1 ]
    run git -C "$REPO_DIR" rev-parse --abbrev-ref HEAD
    [[ "$output" == "feature" ]]
}

@test "queue: transient probe failures are retried" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'OPEN|true|1|false|SUCCESS|||u' \
        FAIL FAIL 'MERGED|false||false|SUCCESS|||u'
    run "$MERGE_PR" -s
    [ "$status" -eq 0 ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "queue: five consecutive probe failures give up without teardown" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'OPEN|true|1|false|SUCCESS|||u' FAIL
    run "$MERGE_PR" -s
    [ "$status" -eq 1 ]
    [[ "$output" == *"could not read PR status from GitHub 5 times in a row — nothing torn down"* ]]
    [ -d "$WORKTREE_DIR" ]
}

@test "merge failure: a conflict says so plainly and tears nothing down" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u'
    : >"$BATS_TEST_TMPDIR/merge-fails"
    echo CONFLICTING >"$BATS_TEST_TMPDIR/mergeable"
    run "$MERGE_PR" -s
    [ "$status" -eq 3 ]
    grep -q "pr view 7 --json mergeable" "$BATS_TEST_TMPDIR/gh.log"
    [[ "$output" == *"Pull Request is not mergeable"* ]]
    [[ "$output" == *"merge-pr: PR #7 has merge conflicts with main — nothing torn down"* ]]
    [[ "$output" == *"merge or rebase origin/main, push, and re-run merge-pr"* ]]
    [ -d "$WORKTREE_DIR" ]
}

@test "merge failure: a non-conflict failure does not mention conflicts" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u'
    : >"$BATS_TEST_TMPDIR/merge-fails"
    echo UNKNOWN >"$BATS_TEST_TMPDIR/mergeable"
    run "$MERGE_PR" -s
    [ "$status" -eq 3 ]
    grep -q "pr view 7 --json mergeable" "$BATS_TEST_TMPDIR/gh.log"
    [[ "$output" == *"Pull Request is not mergeable"* ]]
    [[ "$output" != *"merge conflicts"* ]]
    [ -d "$WORKTREE_DIR" ]
}

@test "merge failure: a failed mergeable lookup keeps gh's status" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u'
    : >"$BATS_TEST_TMPDIR/merge-fails"
    : >"$BATS_TEST_TMPDIR/mergeable-fails"
    run "$MERGE_PR" -s
    [ "$status" -eq 3 ]
    grep -q "pr view 7 --json mergeable" "$BATS_TEST_TMPDIR/gh.log"
    [[ "$output" == *"Pull Request is not mergeable"* ]]
    [[ "$output" != *"merge conflicts"* ]]
    [ -d "$WORKTREE_DIR" ]
}

@test "automerge: auto-merge then queued then merged tears down" {
    _queue_setup 'OPEN|false||false|PENDING|||u' 'OPEN|false||true|PENDING|||u' \
        'OPEN|true|1|false|SUCCESS|||u' 'MERGED|false||false|SUCCESS|||u'
    run "$MERGE_PR" -s
    [ "$status" -eq 0 ]
    [[ "$output" == *"auto-merge enabled — waiting for required checks"* ]]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "automerge: failing head checks tear nothing down" {
    _queue_setup 'OPEN|false||false|PENDING|||u' 'OPEN|false||true|FAILURE|||https://x/pull/7'
    run "$MERGE_PR" -s
    [ "$status" -eq 1 ]
    [[ "$output" == *"required checks failed while waiting for auto-merge — nothing torn down"* ]]
    [[ "$output" == *"https://x/pull/7"* ]]
    [ -d "$WORKTREE_DIR" ]
}

@test "queue: brief unsettled read then queued keeps waiting" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'OPEN|false||false|SUCCESS|||u' \
        'OPEN|true|1|false|SUCCESS|||u' 'MERGED|false||false|SUCCESS|||u'
    run "$MERGE_PR" -s
    [ "$status" -eq 0 ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "queue: neither queued nor auto-merge after grace tears nothing down" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u'
    run "$MERGE_PR" -s
    [ "$status" -eq 1 ]
    [[ "$output" == *"PR is OPEN but neither queued nor set to auto-merge — nothing torn down"* ]]
    [ -d "$WORKTREE_DIR" ]
}

@test "resume: re-run while queued waits without calling gh pr merge" {
    _queue_setup 'OPEN|true|3|false|SUCCESS|||u' 'MERGED|false||false|SUCCESS|||u'
    run "$MERGE_PR" -s
    [ "$status" -eq 0 ]
    [[ "$output" == *"PR already in the merge queue — waiting"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "resume: re-run while auto-merge is pending waits without calling gh pr merge" {
    _queue_setup 'OPEN|false||true|PENDING|||u' 'MERGED|false||false|SUCCESS|||u'
    run "$MERGE_PR" -s
    [ "$status" -eq 0 ]
    [[ "$output" == *"auto-merge already enabled — waiting"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ ! -d "$WORKTREE_DIR" ]
}

# Work done in another pane during the wait must survive teardown: the
# on-probe-2 hook changes the worktree while the PR sits in the queue.
@test "safety: uncommitted change during wait tears nothing down" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'OPEN|true|1|false|SUCCESS|||u' \
        'MERGED|false||false|SUCCESS|||u'
    echo "echo dirty >>'$WORKTREE_DIR/file'" >"$BATS_TEST_TMPDIR/on-probe-2"
    run "$MERGE_PR" -s
    [ "$status" -eq 1 ]
    [[ "$output" == *"worktree gained uncommitted changes while waiting — nothing torn down"* ]]
    [ -d "$WORKTREE_DIR" ]
}

@test "safety: new commit during wait tears nothing down" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'OPEN|true|1|false|SUCCESS|||u' \
        'MERGED|false||false|SUCCESS|||u'
    echo "git -C '$WORKTREE_DIR' -c commit.gpgsign=false commit -q --allow-empty -m mid" \
        >"$BATS_TEST_TMPDIR/on-probe-2"
    run "$MERGE_PR" -s
    [ "$status" -eq 1 ]
    [[ "$output" == *"new commits since the merge started — nothing torn down"* ]]
    [ -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -n "$output" ]
}

@test "safety: --force still tears down a worktree dirtied during wait" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'OPEN|true|1|false|SUCCESS|||u' \
        'MERGED|false||false|SUCCESS|||u'
    echo "echo dirty >>'$WORKTREE_DIR/file'" >"$BATS_TEST_TMPDIR/on-probe-2"
    run "$MERGE_PR" --force -s
    [ "$status" -eq 0 ]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "safety: untracked .nono/ appearing during wait still tears down" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'OPEN|true|1|false|SUCCESS|||u' \
        'MERGED|false||false|SUCCESS|||u'
    echo "mkdir '$WORKTREE_DIR/.nono' && echo '{}' >'$WORKTREE_DIR/.nono/profile.json'" \
        >"$BATS_TEST_TMPDIR/on-probe-2"
    run "$MERGE_PR" -s
    [ "$status" -eq 0 ]
    [[ "$output" == *"discarded untracked .nono/"* ]]
    [ ! -d "$WORKTREE_DIR" ]
}

# #1166: nn may generate an untracked .nono/profile.json in the worktree.
@test "nono: untracked .nono/ alone merges, is discarded, and is logged" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'MERGED|false||false|SUCCESS|||u'
    mkdir .nono
    echo '{}' >.nono/profile.json

    run "$MERGE_PR"
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [[ "$output" == *"merge-pr: warning: discarded untracked .nono/"* ]]
    grep -q "discarded untracked .nono/" "$XDG_STATE_HOME/merge-pr.log"
    [ ! -d "$WORKTREE_DIR" ]
}

@test "nono: another untracked file beside .nono/ still refuses" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'MERGED|false||false|SUCCESS|||u'
    mkdir .nono
    echo '{}' >.nono/profile.json
    echo "work" >stray

    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"uncommitted changes"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ -e "$WORKTREE_DIR/.nono/profile.json" ]
}

@test "nono: a modified tracked .nono/profile.json still refuses" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'MERGED|false||false|SUCCESS|||u'
    mkdir .nono
    echo '{}' >.nono/profile.json
    git add .nono/profile.json
    git -c commit.gpgsign=false commit -q -m "track profile"
    git push -q origin feature
    echo '{"edited": true}' >.nono/profile.json

    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"uncommitted changes"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ -e "$WORKTREE_DIR/.nono/profile.json" ]
}

# kill-worktree-procs runs after the dirty checks, so its stub can add a file
# that only an unforced `git worktree remove` can still catch.
@test "nono: a stray file created after the dirty checks blocks removal" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'MERGED|false||false|SUCCESS|||u'
    mkdir .nono
    echo '{}' >.nono/profile.json
    stub_command kill-worktree-procs 'echo work >"$1/stray"'

    run "$MERGE_PR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"failed to remove worktree"* ]]
    [ -e "$WORKTREE_DIR/stray" ]
}

@test "queue: usage mentions the merge queue" {
    run "$MERGE_PR" --help
    [[ "$output" == *"merge queue"* ]]
    [[ "$output" == *"gh pr merge --disable-auto"* ]]
}

# Ctrl-C during the wait: stop watching, tear nothing down, explain that the
# merge still happens on GitHub. `set -m` gives the background job its own
# process group; otherwise a non-interactive shell starts it with SIGINT
# ignored and the trap could never fire.
@test "queue: Ctrl-C while waiting tears nothing down and prints the hint" {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'OPEN|true|1|false|SUCCESS|||u'
    export MERGE_PR_POLL_INTERVAL=1
    set -m
    "$MERGE_PR" -s >"$BATS_TEST_TMPDIR/out" 2>&1 &
    local pid=$!
    for _ in $(seq 50); do
        [[ -s "$BATS_TEST_TMPDIR/probe-count" ]] && break
        sleep 0.1
    done
    sleep 0.5
    kill -INT "$pid"
    local rc=0
    wait "$pid" || rc=$?
    set +m
    [ "$rc" -eq 130 ]
    run cat "$BATS_TEST_TMPDIR/out"
    [[ "$output" == *"stopped waiting — nothing torn down"* ]]
    [[ "$output" == *"gh pr merge --disable-auto"* ]]
    [ -d "$WORKTREE_DIR" ]
}

@test "queue: failed baseline read is retried so an old ejection is not new" {
    _queue_setup FAIL 'OPEN|false||false|PENDING|RFMQ_old|FAILED_CHECKS|u' \
        'OPEN|false||true|PENDING|RFMQ_old|FAILED_CHECKS|u' 'MERGED|false||false|SUCCESS|RFMQ_old|FAILED_CHECKS|u'
    run "$MERGE_PR" -s
    [ "$status" -eq 0 ]
    [[ "$output" != *"removed from the merge queue"* ]]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "queue: unreadable baseline gives up before calling gh pr merge" {
    _queue_setup FAIL
    run "$MERGE_PR" -s
    [ "$status" -eq 1 ]
    [[ "$output" == *"could not read PR status from GitHub 5 times in a row — nothing torn down"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/merge-was-called" ]
    [ -d "$WORKTREE_DIR" ]
}

_draft_setup() {
    _queue_setup 'OPEN|false||false|SUCCESS|||u' 'MERGED|false||false|SUCCESS|||u'
    : >"$BATS_TEST_TMPDIR/draft"
}

# util-linux script gives merge-pr a TTY on stdin and feeds it the reply.
# Skipped where no pty is available (e.g. the nono sandbox); CI must have one.
_run_draft_in_pty() {
    if ! script -qec true /dev/null >/dev/null 2>&1; then
        [[ -n ${CI:-} ]] && echo "no pty in CI" >&2 && return 1
        skip "no pty"
    fi
    _draft_setup
    run script -qec "$(printf %q "$MERGE_PR") -s" /dev/null <<<"$1"
}

@test "draft: refuses without a TTY and touches nothing" {
    _draft_setup
    run "$MERGE_PR" -s </dev/null
    [ "$status" -eq 1 ]
    [[ "$output" == *"PR #7 is a draft — run gh pr ready, then re-run merge-pr"* ]]
    run grep -E "^pr (ready|merge)" "$BATS_TEST_TMPDIR/gh.log"
    [ "$status" -ne 0 ]
    [ -d "$WORKTREE_DIR" ]
}

@test "draft: TTY yes marks the PR ready, then merges and tears down" {
    _run_draft_in_pty y
    [ "$status" -eq 0 ]
    [[ "$output" == *"PR #7 is a draft. Mark it ready for review and merge?"* ]]
    run grep -E "^pr (ready|merge)" "$BATS_TEST_TMPDIR/gh.log"
    [[ "$output" == "pr ready 7"$'\n'"pr merge"* ]]
    [ ! -d "$WORKTREE_DIR" ]
}

@test "draft: TTY no leaves the draft and tears nothing down" {
    _run_draft_in_pty n
    [ "$status" -eq 1 ]
    [[ "$output" == *"PR #7 left as draft — nothing torn down"* ]]
    run grep -E "^pr (ready|merge)" "$BATS_TEST_TMPDIR/gh.log"
    [ "$status" -ne 0 ]
    [ -d "$WORKTREE_DIR" ]
}
