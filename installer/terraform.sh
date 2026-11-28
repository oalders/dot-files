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

# Bump on a HashiCorp key rotation (apt fails with NO_PUBKEY); never trust
# whatever the URL serves, since that would let a compromised host sign packages.
key_fpr=D55C0D1AC78A8D8126CB631CFC9CA96ACA026560

apt_get=(sudo apt-get -q -o DPkg::Lock::Timeout=600)

# One line per primary key, so a file with an extra key never equals the pin:
# apt trusts every key in a signed-by keyring.
fpr_of() {
    gpg --show-keys --with-colons "$1" 2>/dev/null |
        awk -F: '$1 == "pub" { p = 1; next } $1 == "fpr" && p { print $10; p = 0 }'
}

set -x

# Missing from minimal images such as the Docker test's ubuntu.
if ! is there gpg || ! is there lsb_release; then
    "${apt_get[@]}" install -y --no-install-recommends gnupg lsb-release
fi

need_update=false

if [[ ! -s $keyring || $(fpr_of "$keyring") != "$key_fpr" ]]; then
    new_key=$(mktemp)
    trap 'rm -f "$new_key"' EXIT
    curl -fsSL https://apt.releases.hashicorp.com/gpg | gpg --dearmor >"$new_key"
    if [[ $(fpr_of "$new_key") != "$key_fpr" ]]; then
        echo "HashiCorp key is $(fpr_of "$new_key"), expected $key_fpr; refusing" >&2
        exit 1
    fi
    sudo install -m 0755 -d /etc/apt/keyrings
    sudo install -m 0644 "$new_key" "$keyring"
    need_update=true
fi

source_line="deb [signed-by=$keyring] https://apt.releases.hashicorp.com $(lsb_release -cs) main"
if [[ ! -f $sources_list || $(<"$sources_list") != "$source_line" ]]; then
    sudo install -m 0644 /dev/stdin "$sources_list" <<<"$source_line"
    need_update=true
fi

# Also covers an earlier run whose apt-get update failed after the repo was set up.
# Captured, not piped to grep -q: an early grep exit fails the pipe under pipefail.
if [[ $need_update == true || $(LC_ALL=C apt-cache policy terraform) != *'Candidate: '[0-9]* ]]; then
    "${apt_get[@]}" update
fi

"${apt_get[@]}" install -y --no-install-recommends terraform
