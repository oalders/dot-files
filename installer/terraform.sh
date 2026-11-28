#!/usr/bin/env bash

set -eu -o pipefail

# shellcheck source=bash_functions.sh
source ~/dot-files/bash_functions.sh

# Installs the Terraform CLI from HashiCorp's official APT repo, so future
# upgrades come along with `apt-get upgrade`. Debian/Ubuntu only.

if is os name ne linux; then
    echo "skipping. this is $(is known os name)"
    exit 0
fi

if ! is there apt; then
    echo "Skip terraform.sh (apt not found; only wired up for Debian/Ubuntu)"
    exit 0
fi

if [[ $IS_SUDOER == false ]]; then
    skip_not_sudoer
    exit 0
fi

keyring=/etc/apt/keyrings/hashicorp.gpg
sources_list=/etc/apt/sources.list.d/hashicorp.list

set -x

# Missing from minimal images such as the Docker test's ubuntu.
if ! is there gpg || ! is there lsb_release; then
    sudo apt-get install -y -q --no-install-recommends gnupg lsb-release
fi

# Re-fetch every run: HashiCorp rotates its signing key, and a stale keyring
# breaks every apt-get update with NO_PUBKEY.
need_update=false
new_key=$(mktemp)
trap 'rm -f "$new_key"' EXIT
curl -fsSL https://apt.releases.hashicorp.com/gpg | gpg --dearmor >"$new_key"
if ! cmp -s "$new_key" "$keyring"; then
    sudo install -m 0755 -d /etc/apt/keyrings
    sudo install -m 0644 "$new_key" "$keyring"
    need_update=true
fi

if [[ ! -s $sources_list ]]; then
    echo "deb [signed-by=$keyring] https://apt.releases.hashicorp.com $(lsb_release -cs) main" |
        sudo tee "$sources_list" >/dev/null
    need_update=true
fi

if [[ $need_update == true ]]; then
    sudo apt-get update -q
fi

sudo apt-get install -y -q --no-install-recommends terraform
