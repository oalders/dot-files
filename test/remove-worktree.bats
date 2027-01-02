#!/usr/bin/env bats

load 'helpers.bash'

setup() {
    setup_sandbox
    # #1109: run from STUB_DIR so the stub killer shadows the real one, which
    # could signal the agent session running these tests.
    ln -s "$BIN_DIR/remove-worktree" "$BIN_DIR/docker-teardown" "$STUB_DIR/"
    REMOVE_WORKTREE="$STUB_DIR/remove-worktree"
    stub_command kill-worktree-procs \
        'printf "%s\n" "$*" >>"$BATS_TEST_TMPDIR/kill-worktree-procs.args"'
    # No tmux: stub pgrep so the tmux-session-kill block is skipped (an empty
    # `$(pgrep tmux)` short-circuits it). Mirrors add-worktree.bats.
    stub_command pgrep 'exit 1'
    # Stub docker so the docker-teardown step is hermetic: every query returns
    # empty, so it finds no worktree-owned containers regardless of host state.
    stub_command docker 'exit 0'
    export GIT_CEILING_DIRECTORIES
    GIT_CEILING_DIRECTORIES="$(dirname "$BATS_TEST_TMPDIR")"
}

@test "remove-worktree prints usage with no args" {
    run "$REMOVE_WORKTREE"
    [[ "$output" == *"Usage: remove-worktree"* ]]
}

# Baseline: a plain worktree (no submodule) is removed without -f.
@test "remove-worktree removes a clean worktree without submodules" {
    setup_git_repo
    setup_upstream
    setup_feature_worktree
    # Run from the main repo, as a user would.
    cd "$REPO_DIR"

    run "$REMOVE_WORKTREE" feature
    [ "$status" -eq 0 ]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

@test "remove-worktree passes the worktree path to kill-worktree-procs" {
    setup_git_repo
    setup_upstream
    setup_feature_worktree
    # git reports the symlink-resolved path (macOS /var -> /private/var).
    expected="$(pwd -P)"
    cd "$REPO_DIR"

    run "$REMOVE_WORKTREE" feature
    [ "$status" -eq 0 ]
    [ "$(cat "$BATS_TEST_TMPDIR/kill-worktree-procs.args")" = "$expected" ]
}

# #977: a worktree containing an initialized submodule must be removed
# without the user passing -f. remove-worktree escalates to --force
# internally when .gitmodules is present; without that handling git refuses
# to remove a worktree with an active submodule and this fails.
@test "remove-worktree removes a worktree with a submodule without -f" {
    setup_git_repo
    setup_upstream
    setup_feature_worktree --with-submodule
    cd "$REPO_DIR"

    run "$REMOVE_WORKTREE" feature
    [ "$status" -eq 0 ]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

# #1166: nn may generate an untracked .nono/profile.json in the worktree.
@test "remove-worktree removes a worktree with only an untracked .nono/ without -f" {
    setup_git_repo
    setup_upstream
    setup_feature_worktree
    mkdir .nono
    echo '{}' >.nono/profile.json
    cd "$REPO_DIR"

    run "$REMOVE_WORKTREE" feature
    [ "$status" -eq 0 ]
    [[ "$output" == *".nono/"* ]]
    [ ! -d "$WORKTREE_DIR" ]
    run git -C "$REPO_DIR" branch --list feature
    [ -z "$output" ]
}

@test "remove-worktree keeps .nono/ when another untracked file blocks removal" {
    setup_git_repo
    setup_upstream
    setup_feature_worktree
    mkdir .nono
    echo '{}' >.nono/profile.json
    echo "work" >stray
    cd "$REPO_DIR"

    run "$REMOVE_WORKTREE" feature
    [ "$status" -ne 0 ]
    [ -e "$WORKTREE_DIR/stray" ]
    [ -e "$WORKTREE_DIR/.nono/profile.json" ]
}

@test "remove-worktree main keeps the main checkout's .nono/" {
    setup_git_repo
    mkdir .nono
    echo '{}' >.nono/profile.json

    run "$REMOVE_WORKTREE" main
    [ "$status" -ne 0 ]
    [ -e "$REPO_DIR/.nono/profile.json" ]
}

@test "remove-worktree keeps .nono/ when a modified tracked file blocks removal" {
    setup_git_repo
    setup_upstream
    setup_feature_worktree
    mkdir .nono
    echo '{}' >.nono/profile.json
    echo "work" >>file
    cd "$REPO_DIR"

    run "$REMOVE_WORKTREE" feature
    [ "$status" -ne 0 ]
    grep -q "work" "$WORKTREE_DIR/file"
    [ -e "$WORKTREE_DIR/.nono/profile.json" ]
}

# A submodule's .git is a file, like a linked worktree's.
@test "remove-worktree <submodule path> keeps the submodule's .nono/" {
    setup_submodule_feature_worktree
    mkdir "$SUBMODULE_MAIN/.nono"
    echo '{}' >"$SUBMODULE_MAIN/.nono/profile.json"
    cd "$SUBMODULE_MAIN/.."

    run "$REMOVE_WORKTREE" sub
    [ "$status" -ne 0 ]
    [ -e "$SUBMODULE_MAIN/.nono/profile.json" ]
}
