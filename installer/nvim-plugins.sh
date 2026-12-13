#!/usr/bin/env bash

set -eux

# Same skip as nvim.sh: a fresh headless plugin install hangs in CI and Docker.
if is var GITHUB_WORKSPACE set || [[ -f /.dockerenv ]]; then
    echo "Skip nvim-plugins.sh (CI or Docker)"
    exit 0
fi

if ! is there nvim; then
    exit 0
fi

# restore, not sync: only install commits pinned in nvim/lazy-lock.json.
# Bump plugins deliberately with :Lazy update and commit the lockfile.
nvim --headless "+Lazy! restore" +qa
