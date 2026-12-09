#!/usr/bin/env bash

# May need to sudo apt install libfuse2 on Ubuntu >= 22.04
# https://docs.appimage.org/user-guide/troubleshooting/fuse.html

set -eux -o pipefail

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

# Private dir so a stale or swapped download can never be the one verified.
work=$(mktemp -d "${TMPDIR:-/tmp}/nvim-install.XXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"

if (is os id eq ubuntu && is os version gte 22.04) || (is os id eq debian); then
    sudo apt install -y libfuse2
fi

# shellcheck source=bash_functions.sh
source ~/dot-files/bash_functions.sh

# Pinned so upgrades are deliberate. Releases ship no checksum files, so bump the
# digests with the version: gh api repos/neovim/neovim/releases/tags/<tag> -q '.assets[].digest'
URL=https://github.com/neovim/neovim/releases/download/v0.13.0/

if is os name eq darwin; then
    if is arch eq arm64; then
        dir=nvim-macos-arm64
    else
        dir=nvim-macos-x86_64
    fi
    download_file="$dir.tar.gz"
elif is arch eq arm64; then
    download_file=nvim-linux-arm64.appimage
elif is arch eq amd64; then
    download_file=nvim-linux-x86_64.appimage
else
    echo "No nvim build for $(is known arch)" >&2
    exit 1
fi

# case, not an associative array: macOS ships bash 3.2.
case $download_file in
    nvim-linux-arm64.appimage) sha256=f25c7ac4b9c8d33d7f502d645db177868c4023b7f82efbbb59dc0372fe0e94c7 ;;
    nvim-linux-x86_64.appimage) sha256=d5858ee18ca10964e5534b07e6f39764aadf437cae98df7d8fbc21f820a7e99d ;;
    nvim-macos-arm64.tar.gz) sha256=e7370c530d093f0e3091fb49a0251f541bfa2dcadc09f39acc78521e0f011c47 ;;
    nvim-macos-x86_64.tar.gz) sha256=3762e9267659514fd361f3bed754be47ac28b416c4fa83098c88ff2a286eee79 ;;
    *)
        echo "No pinned sha256 for $download_file" >&2
        exit 1
        ;;
esac

curl -LO --fail --proto '=https' "$URL$download_file"
if is there sha256sum; then
    echo "$sha256  $download_file" | sha256sum --check --strict -
else
    echo "$sha256  $download_file" | shasum -a 256 --check -
fi

mkdir -p "$HOME/local/bin"
if is os name eq darwin; then
    tar xzvf "$download_file"
    dest="$HOME/local/bin/nvim-macos"
    # Stage beside the target: a cross-filesystem mv from $TMPDIR is a non-atomic copy.
    mv "$dir" "$dest.new"
    rm -rf "$dest"
    mv "$dest.new" "$dest"
    # tar keeps the build's mtime, which would defeat the age check above
    touch "$dest/bin/nvim"
    rm -f "$HOME/local/bin/nvim"
    add_path "$HOME/local/bin/nvim-macos/bin"
else
    chmod u+x "$download_file"
    mv "$download_file" "$HOME/local/bin/nvim.new"
    mv "$HOME/local/bin/nvim.new" "$HOME/local/bin/nvim"
fi

echo "done nvim install"

# nvim --headless "+Lazy! sync" +qa
nvim --headless "+MasonToolsUpdateSync" +qa

exit 0
