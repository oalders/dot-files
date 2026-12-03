#!/usr/bin/env bats

load 'helpers.bash'
bats_require_minimum_version 1.5.0

# Linux + apt + sudoer, with every external command stubbed to log its argv.
setup() {
    setup_sandbox
    export HOME="$BATS_TEST_TMPDIR/home" LOG="$BATS_TEST_TMPDIR/log"
    mkdir -p "$HOME/dot-files"
    : >"$HOME/dot-files/bash_functions.sh"
    for cmd in curl apt-get npm debounce; do
        stub_command "$cmd" "echo \"$cmd \$*\" >>\"\$LOG\""
    done
    stub_command is '[[ "$*" != "os name eq darwin" ]]'
    stub_command sudo 'echo "sudo $*" >>"$LOG"'
    stub_command dpkg-query 'echo "${NODEJS_VERSION:-24.15.0-1nodesource1}"'
    stub_command fnm 'echo "fnm $*" >>"$LOG"; [[ $1 != install ]] || exit "${FNM_INSTALL_STATUS:-0}"'
    cd "$BATS_TEST_TMPDIR" || return
    mkdir -p node_modules/.bin
    printf '#!/bin/sh\n' >node_modules/.bin/tree-sitter
    chmod +x node_modules/.bin/tree-sitter
}

@test "fnm-supplied node replaces NodeSource's nodejs" {
    run bash "$SCRIPT_DIR/installer/npm.sh"
    [ "$status" -eq 0 ]
    grep -qx 'sudo apt-get purge -y nodejs' "$LOG"
    grep -q '^sudo rm -f .*/etc/apt/sources.list.d/nodesource.sources' "$LOG"
    run ! grep -q -e curl -e 'sudo -E bash' "$LOG"
}

@test "failed fnm install leaves nodejs in place" {
    FNM_INSTALL_STATUS=1 run bash "$SCRIPT_DIR/installer/npm.sh"
    [ "$status" -ne 0 ]
    run ! grep -q '^sudo' "$LOG"
}

@test "distro nodejs is never purged" {
    NODEJS_VERSION=18.19.1+dfsg-6ubuntu5 run bash "$SCRIPT_DIR/installer/npm.sh"
    [ "$status" -eq 0 ]
    run ! grep -q '^sudo' "$LOG"
}
