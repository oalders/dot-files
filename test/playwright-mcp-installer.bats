#!/usr/bin/env bats

load 'helpers.bash'
bats_require_minimum_version 1.5.0

# Generate the npx wrapper with node, npm and the playwright install stubbed.
setup() {
    setup_sandbox
    export HOME="$BATS_TEST_TMPDIR/home"
    mkdir -p "$HOME/dot-files/bin" "$HOME/dot-files/node_modules/@playwright/mcp" \
        "$HOME/dot-files/node_modules/.bin"
    stub_command is '[[ "$*" != "there fnm" ]]'
    stub_command npm 'exit 0'
    touch "$HOME/cli.js"
    stub_command node '[[ $1 != -e ]] || printf %s "$HOME/cli.js"'
    stub_command playwright-mcp 'exit 0'
    ln -s "$STUB_DIR/playwright-mcp" "$HOME/dot-files/node_modules/.bin/playwright-mcp"
    bash "$SCRIPT_DIR/installer/playwright-mcp.sh"
    mkdir "$BATS_TEST_TMPDIR/next"
    # Listed twice: the wrapper must skip every copy of itself.
    wrapper_path="$HOME/dot-files/bin:$HOME/dot-files/bin:$BATS_TEST_TMPDIR/next"
}

@test "npx wrapper hands other calls to the next npx on PATH" {
    printf '#!/bin/sh\necho "next npx $*"\n' >"$BATS_TEST_TMPDIR/next/npx"
    chmod +x "$BATS_TEST_TMPDIR/next/npx"
    run env PATH="$wrapper_path" npx cowsay hi
    [ "$status" -eq 0 ]
    [ "$output" = "next npx cowsay hi" ]
}

@test "npx wrapper exits 127 with no other npx on PATH" {
    run -127 env PATH="$wrapper_path" npx cowsay hi
    [[ $output == *"no npx on PATH besides"* ]]
}
