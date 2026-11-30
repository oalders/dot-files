#!/usr/bin/env bash

set -eu -o pipefail

# shellcheck source=bash_functions.sh
source ~/dot-files/bash_functions.sh

add_path "$HOME/local/bin"

if is os name ne darwin; then
    exit 0
fi

if ! is there brew; then
    tmpscript=$(mktemp)
    trap 'rm -f "$tmpscript"' EXIT
    curl -fsSL -o "$tmpscript" https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh
    /usr/bin/env bash "$tmpscript"
    add_path "/opt/homebrew/bin"
fi

set -x
brew config
brew update -v
# fnm supplies node now (installer/npm.sh); remove it before brew upgrade
# rebuilds it. jsonlint was its only dependent here.
for formula in jsonlint node; do
    if brew list "$formula" &>/dev/null; then
        brew uninstall "$formula" || true
    fi
done
brew upgrade

# brew cleanup causes some failures on GitHub around OpenSSL. Those
# failures are hard to debug and probably not helpful to spend time on when
# I so rarely set up a brand new macOS environment.
brew cleanup
brew doctor || true

# Homebrew 6+ ignores third-party taps unless they're explicitly trusted.
# Trust the taps we deliberately use so brew bundle can load them.
if brew help trust >/dev/null 2>&1; then
    brew trust --tap buo/cask-upgrade
    brew trust --tap felixkratz/formulae
    brew trust --tap nikitabobko/tap
fi

# tailscale-app was dropped from brew/defaults (see the comment there), but
# dropping it from the Brewfile does not deregister an already-installed cask,
# and `brew cu` upgrades `auto_updates` casks that plain `brew upgrade` skips.
# Its upgrade is uninstall-then-install, and the uninstall stanza's
# `pkgutil: com.tailscale.ipn.macsys` takes the node key with it, so the host
# re-registers as a new tailnet machine and gets renamed `<host>-1`, `-2`, ...
# Pin it so `brew cu` leaves it alone; the app self-updates via Sparkle anyway.
# Deliberately not `brew uninstall --cask tailscale-app` -- that runs the very
# uninstall stanza we are avoiding.
if brew list --cask tailscale-app &>/dev/null; then
    brew cu pin tailscale-app || true
fi

brew bundle install --file=brew/defaults
brew bundle install --file=brew/local-only
# brew bundle install --file=brew/mas

# macOS ships bash 3.2, which is too old for this setup (e.g. oh-my-posh's
# generated init uses bash 4.2+ syntax like `[[ -v MC_SID ]]`). The brewfile
# above installs a modern bash, so register it and make it the login shell.
brew_bash="$(brew --prefix)/bin/bash"
if [ -x "$brew_bash" ]; then
    if ! grep -qxF "$brew_bash" /etc/shells; then
        echo "$brew_bash" | sudo tee -a /etc/shells >/dev/null
    fi
    current_shell=$(dscl . -read "/Users/$USER" UserShell | awk '{print $2}')
    if [ "$current_shell" != "$brew_bash" ]; then
        chsh -s "$brew_bash"
    fi
fi

#if is os version gte 14; then
#brew install borders
#fi

# if we keep cask "karabiner-elements" in the brewfile we get a dialog asking
# us to choose a keyboard layout every time this file is executed.
if ! brew list --cask | grep karabiner-elements; then
    brew install --cask karabiner-elements
fi

exit 0
