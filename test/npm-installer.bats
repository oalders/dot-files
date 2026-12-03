#!/usr/bin/env bats
# shellcheck disable=SC2154 # bats run --separate-stderr sets $stderr

load 'helpers.bash'
bats_require_minimum_version 1.5.0

nodesource_files=(/etc/apt/sources.list.d/nodesource.sources
    /etc/apt/sources.list.d/nodesource.list
    /usr/share/keyrings/nodesource.gpg
    /etc/apt/keyrings/nodesource.gpg
    /etc/apt/preferences.d/nodejs
    /etc/apt/preferences.d/nsolid)

# Linux + apt + sudoer, with every external command stubbed to log its argv.
setup() {
    setup_sandbox
    export HOME="$BATS_TEST_TMPDIR/home" LOG="$BATS_TEST_TMPDIR/log"
    mkdir -p "$HOME/dot-files"
    : >"$HOME/dot-files/bash_functions.sh"
    for cmd in curl apt-get npm debounce; do
        stub_command "$cmd" "echo \"$cmd \$*\" >>\"\$LOG\""
    done
    stub_command is 'case "$*" in
    "user sudoer") exit "${IS_SUDOER_STATUS:-0}" ;;
esac'
    stub_command sudo 'echo "sudo $*" >>"$LOG"'
    # An empty NODEJS_VERSION means nodejs isn't installed.
    stub_command dpkg-query 'v=${NODEJS_VERSION-24.15.0-1nodesource1}
[[ -n $v ]] || exit 1
echo "$v"'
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
    rm_line=" $(grep '^sudo rm -f ' "$LOG") "
    for path in "${nodesource_files[@]}"; do
        [[ $rm_line == *" $path "* ]] || return 1
    done
    run ! grep -Evx 'sudo (apt-get purge -y nodejs|rm -f .*)' <(grep '^sudo' "$LOG")
}

@test "failed fnm install leaves nodejs in place" {
    FNM_INSTALL_STATUS=1 run bash "$SCRIPT_DIR/installer/npm.sh"
    [ "$status" -ne 0 ]
    grep -qx 'fnm install --lts' "$LOG"
    run ! grep -q '^sudo' "$LOG"
}

@test "distro nodejs is never purged" {
    NODEJS_VERSION=18.19.1+dfsg-6ubuntu5 run --separate-stderr bash "$SCRIPT_DIR/installer/npm.sh"
    [ "$status" -eq 0 ]
    run ! grep -q '^sudo' "$LOG"

    IS_SUDOER_STATUS=1 NODEJS_VERSION=18.19.1+dfsg-6ubuntu5 run --separate-stderr bash "$SCRIPT_DIR/installer/npm.sh"
    [ "$status" -eq 0 ]
    run ! grep -q '^NodeSource' <<<"$stderr"
}

@test "no nodejs package means no sudo" {
    NODEJS_VERSION='' run bash "$SCRIPT_DIR/installer/npm.sh"
    [ "$status" -eq 0 ]
    run ! grep -q '^sudo' "$LOG"
}

@test "non-sudoer with NodeSource's nodejs is told how to purge it" {
    IS_SUDOER_STATUS=1 run --separate-stderr bash "$SCRIPT_DIR/installer/npm.sh"
    [ "$status" -eq 0 ]
    warning=$(grep '^NodeSource' <<<"$stderr")
    [[ $warning == *"sudo apt-get purge -y nodejs && sudo rm -f "* ]]
    for path in "${nodesource_files[@]}"; do
        [[ "$warning " == *" $path "* ]] || return 1
    done
    run ! grep -q '^sudo' "$LOG"
}
