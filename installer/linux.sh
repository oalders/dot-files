#!/usr/bin/env bash

set -eu -o pipefail

# shellcheck source=bash_functions.sh
source ~/dot-files/bash_functions.sh

add_path "$HOME/local/bin"

if is os name ne linux; then
    echo "skipping. this is $(is known os name)"
    exit 0
fi

if [[ $IS_SUDOER == false ]]; then
    skip_not_sudoer
    exit 0
fi

set -x

if ! is there apt; then
    sudo dnf install -y -q \
        age \
        bubblewrap \
        chafa \
        cpanminus \
        curl \
        expat-devel \
        fd-find \
        glibc-langpack-en \
        hunspell \
        hunspell-en-US \
        jq \
        npm \
        pandoc \
        pngquant \
        python3-setuptools \
        ripgrep \
        tig \
        tree
    exit 0
else

    debounce 12 h sudo apt-get update -q -o DPkg::Lock::Timeout=600

    packages=(
        age
        bubblewrap
        build-essential
        chafa
        cpanminus
        curl
        hunspell
        hunspell-en-us
        jq
        libexpat1-dev
        libnet-ssleay-perl
        libsecret-tools
        locales
        locate
        luarocks
        pandoc
        pipx
        pngquant
        python3-pip
        python3-setuptools
        ripgrep
        shellcheck
        tig
        tree
        trurl
    )

    # gnome-keyring pulls in a GTK4/GCR desktop stack (libgtk-4-1,
    # libgcr-ui-3-1, pinentry-gnome3, ...) that's only useful for an
    # interactive desktop session storing git credentials. CI never launches
    # the keyring daemon, so skip it there to avoid downloading packages
    # nothing exercises. IS_GITHUB comes from bash_functions.sh (sourced
    # above), the repo's existing "are we in CI" signal.
    if [[ $IS_GITHUB == false ]]; then
        packages+=(gnome-keyring)
    fi

    # Wait out unattended-upgrades rather than failing on the dpkg lock.
    sudo apt-get install -y -q -o DPkg::Lock::Timeout=600 \
        --no-install-recommends --autoremove "${packages[@]}"

    # bashrc sets LC_TIME=en_GB.UTF-8 only when this locale exists.
    if ! locale -a | grep -qix 'en_GB\.utf-\?8'; then
        grep -qx 'en_GB.UTF-8 UTF-8' /etc/locale.gen ||
            echo 'en_GB.UTF-8 UTF-8' | sudo tee -a /etc/locale.gen
        sudo locale-gen
    fi
fi

if ! is there go; then
    bash installer/golang.sh
    add_path /usr/local/go/bin
    add_path "$HOME"/local/bin/go/bin
fi

if ! is there go; then
    echo "Go could not be installed or could not be found"
    exit 1
fi

exit 0
