#!/usr/bin/env bash

set -eu

in="$HOME/local/bin"

# shellcheck source=path_functions.sh
source ~/dot-files/path_functions.sh

test -d "$in" || mkdir -p "$in"
add_path "$in"

# set -x

# Simplified debounce function for bootstrapping (before "is" is available)
# Hardcoded to check if file is older than 1 day
db() {
    if [ $# -lt 1 ]; then
        echo "🤬 Not enough arguments provided. Usage: db something"
        return
    fi

    # exit as early as possible if we can't create the cache dir
    # test -d appears to be slightly faster (3ms?) than mkdir -p
    cache_dir=~/.cache/debounce
    test -d $cache_dir || mkdir -p $cache_dir

    # everything is runnable
    target="$*"

    # file is $target with slashes converted to dashes
    file=$(echo "$target" | tr / -)

    debounce="$cache_dir/$file"

    # Check if file exists and is less than 1 day old
    if [ -f "$debounce" ] && find "$debounce" -mtime -1 2>/dev/null | grep -q .; then
        echo "🚥 will not run $target more than once per day"
        return
    fi

    "$@" && touch "$debounce"
}

# can't use "is" here as we may not yet have it
if [[ ! "$(command -v curl)" && "$(command -v apt-get)" ]]; then
    if [[ ! "$(command -v sudo)" ]]; then
        apt-get update && apt-get install sudo --autoremove -y
    fi
    sudo apt-get install curl --autoremove -y
fi

# `is` isn't installed yet on a fresh box (it comes from ubi, below), so this is
# one of the few places that has to fall back to `command -v`.
if [ -z "${GITHUB_TOKEN:-}" ] && command -v gh &>/dev/null && gh auth token &>/dev/null; then
    GITHUB_TOKEN="$(gh auth token)"
    export GITHUB_TOKEN
fi

maybe_install() {
    project="$1"
    shift
    db ubi --project "$project" --in "$in" "$@"
}

UBI_VERSION=v0.9.0
if [ ! -f "$in/ubi" ]; then
    tmpscript=$(mktemp)
    trap 'rm -f "$tmpscript"' EXIT
    curl --silent --location \
        -o "$tmpscript" \
        "https://raw.githubusercontent.com/houseabsolute/ubi/$UBI_VERSION/bootstrap/bootstrap-ubi.sh"
    TARGET=$in sh "$tmpscript"
else
    db "$in/ubi" --self-upgrade
fi

# there's a bit of a bootstrapping issue here, so we'll use the bash function
# to debounce debounce
db ubi --project oalders/debounce --in "$in"

# maybe_install air-verse/air
# nono v0.74.0+ needs Landlock ABI V6 (LANDLOCK_SCOPE_SIGNAL, kernel >= 6.12)
# for its supervised credential-proxy mode; on an older kernel every
# network-enabled `nn` launch aborts at sandbox init. bin/nn preflights this and
# prints the real cause (bin/nono-preflight). To run on a kernel < 6.12, either
# upgrade (bin/upgrade-to-hwe-kernel.sh) or pin an older nono here (--tag
# v0.73.0). See https://github.com/oalders/dot-files/issues/1024.
maybe_install nolabs-ai/nono --tag v0.83.0
maybe_install atanunq/viu
maybe_install bensadeh/tailspin --exe tspin
maybe_install charmbracelet/gum
maybe_install cloudflare/cloudflared
maybe_install crate-ci/typos
maybe_install golangci/golangci-lint
maybe_install hetznercloud/cli --exe hcloud
maybe_install houseabsolute/omegasort
maybe_install houseabsolute/precious
maybe_install jesseduffield/lazydocker
maybe_install jesseduffield/lazygit
maybe_install jqlang/jq
maybe_install junegunn/fzf
maybe_install kubernetes-sigs/kustomize
maybe_install mgdm/htmlq
maybe_install oalders/clodhopper
maybe_install oalders/is
maybe_install oalders/terminal-time
# fnm-linux.zip is x86_64-only, but ubi will pick it on any Linux arch.
if is os name eq linux && is arch eq arm64; then
    maybe_install Schniz/fnm --matching arm64 --tag v1.39.0
else
    maybe_install Schniz/fnm --tag v1.39.0
fi
# Without a default, fnm errors on every cd outside a project with a Node pin.
if is there fnm && ! fnm list | grep -q default; then
    fnm default system
fi
maybe_install shssoichiro/oxipng
maybe_install sigstore/cosign
maybe_install tummychow/git-absorb

# On darwin these come from Homebrew (brew/defaults): eza ships no macOS
# binaries, and hugo only ships .pkg archives, which ubi can't extract.
if ! is os name eq darwin; then
    maybe_install eza-community/eza
    maybe_install gohugoio/hugo --matching extended --tag v0.161.1
    maybe_install hadolint/hadolint
    maybe_install forgejo-contrib/forgejo-cli --forge forgejo --exe fj
fi

if is cli output stdout hostname eq wolfblitzer; then
    delta_version=0.16.5
    if is cli version delta ne $delta_version; then
        ubi --url https://github.com/dandavison/delta/releases/download/${delta_version}/git-delta_${delta_version}_amd64.deb --in /tmp/ubi
        sudo dpkg -i /tmp/ubi/delta
    fi
elif is os name eq darwin && is arch eq amd64; then
    # delta stopped shipping x86_64 macOS binaries after 0.18.2, so this Intel
    # Mac must pin to the last release that has one.
    maybe_install dandavison/delta --tag 0.18.2
elif is os name eq darwin || is os id eq ubuntu; then
    maybe_install dandavison/delta
else
    maybe_install dandavison/delta --matching musl
fi

if is os name eq darwin; then
    if ! is there bat || is cli version bat ne 0.24.0; then
        ubi --in "$in" \
            --url https://github.com/sharkdp/bat/releases/download/v0.23.0/bat-v0.23.0-x86_64-apple-darwin.tar.gz
    fi
else
    maybe_install sharkdp/bat
fi

maybe_install cli/cli --exe gh

url=https://raw.githubusercontent.com/junegunn/fzf/v0.71.0/bin/fzf-tmux
target="$HOME/local/bin/fzf-tmux"

if ! is there fzf-tmux; then
    curl -o "$target" "$url"
    chmod 755 "$target"
fi

# if is there gh && ! gh extension list | grep --quiet copilot; then
#     gh extension install github/gh-copilot || true
# fi

if is there gh; then
    if ! gh extension list | grep --quiet gh-dash; then
        db gh extension install dlvhdr/gh-dash || true
    fi
    if ! gh extension list | grep --quiet gh-stack; then
        db gh extension install github/gh-stack || true
    fi
    # `extension install` never upgrades, so keep all extensions current here.
    db gh extension upgrade --all || true
fi

# ensure is completions are up to date
# shellcheck disable=SC2016
db bash -c 'eval "$(is install-completions)"'
