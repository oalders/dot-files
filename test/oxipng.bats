#!/usr/bin/env bats

load 'helpers.bash'

@test "oxipng optimises a PNG" {
    command -v oxipng >/dev/null || [[ -n ${GITHUB_ACTIONS:-} ]] || skip "oxipng not installed; run installer/ubi.sh"
    png_fixture "$BATS_TEST_TMPDIR/in.png"
    run oxipng --out "$BATS_TEST_TMPDIR/out.png" "$BATS_TEST_TMPDIR/in.png"
    [ "$status" -eq 0 ]
    [ "$(head -c 4 "$BATS_TEST_TMPDIR/out.png" | tail -c 3)" = PNG ]
}
