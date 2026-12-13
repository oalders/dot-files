#!/usr/bin/env bash

set -eu -o pipefail

# Installs or upgrades the Bitwarden CLI (bw) into ~/local/bin on Linux from
# the latest cli-v* GitHub release. Not run by install.sh; run it directly.

# shellcheck source=bash_functions.sh
source ~/dot-files/bash_functions.sh

if is os name ne linux; then
    echo "skipping. this is $(is known os name)"
    exit 0
fi

case "$(uname -m)" in
    x86_64) suffix=linux ;;
    aarch64 | arm64) suffix=linux-arm64 ;;
    *)
        echo "No Bitwarden CLI build for $(uname -m)" >&2
        exit 1
        ;;
esac

# The token goes in a curl config on an fd so it stays out of ps output.
github_auth() {
    if [[ -n ${GITHUB_TOKEN:-} ]]; then
        printf 'header = "Authorization: Bearer %s"\n' "$GITHUB_TOKEN"
    fi
}

# bitwarden/clients also releases the desktop app, browser extension and web
# vault, so pick the newest stable cli-v* tag rather than /releases/latest.
release=$(curl -fsSL --proto '=https' -K <(github_auth) \
    'https://api.github.com/repos/bitwarden/clients/releases?per_page=100' |
    jq -c '[.[] | select((.tag_name // "" | test("^cli-v[0-9]+\\.[0-9]+\\.[0-9]+$"))
        and (.prerelease | not) and (.draft | not))][0] // empty')

version=$(jq -r '.tag_name // "" | ltrimstr("cli-v")' <<<"${release:-null}")
if [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "No stable cli-v* release in the latest 100 bitwarden/clients releases" >&2
    exit 1
fi
asset="bw-oss-$suffix-$version.zip"

bin="$HOME/local/bin/bw"
if [[ -x $bin ]] && [[ $("$bin" --version 2>/dev/null) == "$version" ]]; then
    echo "bw $version is already installed"
    exit 0
fi

url=$(jq -r --arg a "$asset" 'first(.assets[] | select(.name == $a)) | .browser_download_url' <<<"$release")
digest=$(jq -r --arg a "$asset" 'first(.assets[] | select(.name == $a)) | .digest' <<<"$release")

if [[ -z $url || $url == null || ! $digest =~ ^sha256:[0-9a-f]{64}$ ]]; then
    echo "Could not find $asset with a sha256 digest in cli-v$version" >&2
    exit 1
fi

workdir=$(mktemp -d "${TMPDIR:-/tmp}/bitwarden-cli.XXXXXX")
trap 'rm -rf "$workdir"' EXIT

curl -fsSL --proto '=https' -o "$workdir/$asset" "$url"
echo "${digest#sha256:}  $workdir/$asset" | sha256sum --check --strict --quiet

unzip -q "$workdir/$asset" bw -d "$workdir"
mkdir -p "$HOME/local/bin"
install -m 0755 "$workdir/bw" "$bin"

echo "Installed bw $("$bin" --version) to $bin"
