#!/usr/bin/env bash

set -eu -o pipefail

# shellcheck source=bash_functions.sh
source ~/dot-files/bash_functions.sh

set -x

target_version=24

# Minimum full version, not just the major. Recent npm releases refuse to run
# on older 24.x builds (npm 12 wants ^24.15.0), so a major-only check would
# leave a stale node in place and every npm command would warn.
min_version=24.15.0
if is os name eq linux && is there apt && (! is there node || is cli version node lt $min_version) && is user sudoer; then
    tmpscript=$(mktemp)
    trap 'rm -f "$tmpscript"' EXIT
    curl -sL -o "$tmpscript" https://deb.nodesource.com/setup_$target_version.x
    sudo -E bash "$tmpscript"
    sudo apt-get install -y nodejs
fi

# Shells that don't put ~/dot-files/node_modules/.bin on PATH (e.g. agent
# sandboxes) get the npm bundled with the nodesource package, which lags.
if is os name eq linux && is there apt && is user sudoer; then
    debounce 1 d sudo npm install -g npm@latest
fi

# macOS takes Node from fnm's prebuilt binaries, not Homebrew, whose node lags
# and on macOS past bottle support rebuilds llvm from source to upgrade.
if is os name eq darwin && is there fnm; then
    debounce 1 d fnm install --lts
    fnm default lts-latest
    eval "$(fnm env --shell bash)"
fi

# fnm's shims precede node_modules/.bin on PATH, so each fnm node's bundled
# npm is what actually runs. npmrc's global prefix would send -g installs to
# ~/.npm-packages instead, hence --prefix. Old nodes may reject npm@latest.
if is there fnm; then
    for v in $(fnm list | awk '$2 ~ /^v/ {print $2}'); do
        if ! node_bin=$(fnm exec --using="$v" node -p process.execPath) || [[ -z $node_bin ]]; then
            echo "Could not resolve fnm node $v" >&2
            continue
        fi
        node_prefix=${node_bin%/bin/node}
        debounce 1 d fnm exec --using="$v" npm install -g --prefix "$node_prefix" npm@latest ||
            echo "Could not upgrade npm for fnm node $v" >&2
    done
fi

debounce --local 1 d npm install npm@latest
debounce --local 1 d npm install

# npm 12 skipped the binary download before allowScripts listed tree-sitter-cli,
# and npm install won't retry it for an already-installed package.
if ! node_modules/.bin/tree-sitter --version >/dev/null 2>&1; then
    npm rebuild tree-sitter-cli
fi

exit 0
