#!/usr/bin/env bash

set -eu -o pipefail

# shellcheck source=bash_functions.sh
source ~/dot-files/bash_functions.sh

set -x

# Node comes from fnm's prebuilt binaries: Homebrew's node lags (and past bottle
# support rebuilds llvm), and NodeSource's setup script runs as root.
if is there fnm; then
    fnm install --lts
    fnm default lts-latest
    eval "$(fnm env --shell bash)"
    # Only NodeSource's node: a distro nodejs may have dependent packages.
    if is os name eq linux && is there apt &&
        [[ $(dpkg-query -W -f='${Version}' nodejs 2>/dev/null) == *nodesource* ]]; then
        nodesource_files=(/etc/apt/sources.list.d/nodesource.sources
            /etc/apt/sources.list.d/nodesource.list
            /usr/share/keyrings/nodesource.gpg
            /etc/apt/keyrings/nodesource.gpg
            /etc/apt/preferences.d/nodejs
            /etc/apt/preferences.d/nsolid)
        # Passwordless sudo only, so unattended runs never stop at a prompt.
        if is user sudoer; then
            sudo apt-get purge -y nodejs
            sudo rm -f "${nodesource_files[@]}"
        else
            echo "NodeSource's nodejs is still installed; remove it with:" \
                "sudo apt-get purge -y nodejs && sudo rm -f ${nodesource_files[*]}" >&2
        fi
    fi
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
