#!/usr/bin/env bats

load 'helpers.bash'

@test "pngquant runs on a PNG" {
    is there pngquant || [[ -n ${GITHUB_ACTIONS:-} ]] || skip "pngquant not installed; run installer/linux.sh or homebrew.sh"
    png_fixture "$BATS_TEST_TMPDIR/in.png"
    run pngquant --output "$BATS_TEST_TMPDIR/out.png" "$BATS_TEST_TMPDIR/in.png"
    [ "$status" -eq 0 ]
    [ "$(head -c 4 "$BATS_TEST_TMPDIR/out.png" | tail -c 3)" = PNG ]
}
