#!/usr/bin/env bash

# May need to sudo apt install libfuse2 on Ubuntu >= 22.04
# https://docs.appimage.org/user-guide/troubleshooting/fuse.html

set -eux

# Nothing in CI or the Docker test uses nvim, and a fresh headless plugin sync hangs there.
if is var GITHUB_WORKSPACE set || [[ -f /.dockerenv ]]; then
    echo "Skip nvim.sh (CI or Docker)"
    exit 0
fi

if is there nvim && is cli age nvim lt 18 hours; then
    exit
fi

if is os id eq raspbian; then
    exit
fi

cd /tmp || exit

if (is os id eq ubuntu && is os version gte 22.04) || (is os id eq debian); then
    sudo apt install libfuse2
fi

# shellcheck source=bash_functions.sh
source ~/dot-files/bash_functions.sh

set -x

# Pinned so upgrades are deliberate; 0.13-dev nightlies left orphaned `nvim --embed` servers hung on exit.
URL=https://github.com/neovim/neovim/releases/download/v0.13.0/

if is os name eq darwin; then
    if is arch eq arm64; then
        dir=nvim-macos-arm64
    else
        dir=nvim-macos-x86_64
    fi
    download_file="$dir.tar.gz"
    rm -rf $dir
else
    download_file=nvim-linux-x86_64.appimage
fi

curl -LO --fail -z $download_file "$URL$download_file"
if curl -LO --fail -z "$download_file.sha256sum" "$URL$download_file.sha256sum"; then
    if is there sha256sum; then
        sha256sum --check --strict "$download_file.sha256sum"
    elif is there shasum; then
        shasum -a 256 --check "$download_file.sha256sum"
    fi
else
    echo "WARNING: could not download checksum file for $download_file -- skipping verification" >&2
fi

if is os name eq darwin; then
    tar xzvf $download_file
    dest="$HOME/local/bin/nvim-macos"
    rm -rf "$dest"
    mv "$dir" "$dest"
    # tar keeps the build's mtime, which would defeat the age check above
    touch "$dest/bin/nvim"
    rm -f "$HOME/local/bin/nvim"
    add_path "$HOME/local/bin/nvim-macos/bin"
else
    chmod u+x $download_file
    mv $download_file "$HOME/local/bin/nvim"
fi

echo "done nvim install"

# nvim --headless "+Lazy! sync" +qa
nvim --headless "+MasonToolsUpdateSync" +qa

exit 0
