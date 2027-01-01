#!/usr/bin/env bash

set -eu -o pipefail

# shellcheck source=bash_functions.sh
source bash_functions.sh

prefix=~/dot-files

directories=(
    "$(bat --config-dir)"
    ~/.claude/skills
    ~/.claude/themes
    ~/.config/oh-my-posh/themes
    ~/.config/claude-pulse
    ~/.config/gh-dash
    ~/.config/lazygit
    ~/.config/mcphub
    ~/.config/nix
    ~/.config/nono/profiles
    ~/.config/perlimports
    ~/.config/sqlfluff
    ~/.config/wezterm
    ~/.config/yamllint
    ~/.cpanreporter
    ~/local/bin
    ~/.npm-packages
    ~/.re.pl
)

if is os name eq darwin; then
    directories+=("$HOME/.config/karabiner")
    directories+=("$HOME/hammerspoon")
fi

for dir in "${directories[@]}"; do
    mkdir -p "$dir"
done

nvim_conf_dir="$HOME/.config/nvim"
# Simplify after deployed to all environments
if [[ -d $nvim_conf_dir && ! -L $nvim_conf_dir ]]; then
    unlink "$nvim_conf_dir/init.vim"
    rmdir "$nvim_conf_dir"
elif [[ ! -L $nvim_conf_dir ]]; then
    echo "$nvim_conf_dir should create symlink"
    ln -sf $prefix/nvim "$nvim_conf_dir"
fi

ln -sf $LINK_FLAG $prefix/dzil ~/.dzil
ln -sf $LINK_FLAG $prefix/sqitch ~/.sqitch

files=(
    "ackrc"
    "bash_profile"
    "bashrc"
    "dataprinter"
    "digrc"
    "editorconfig"
    "gitignore_global"
    "golangci.yml"
    "inputrc"
    "minicpanrc"
    "perlcriticrc"
    "perltidyrc"
    "prettierrc.yaml"
    "profile"
    "proverc"
    "psqlrc"
    "shellcheckrc"
    "sqliterc"
    "tigrc"
)

for file in "${files[@]}"; do
    ln -sf "$prefix/$file" ~/."$file"
done

# Copy npmrc instead of symlinking so npm can add auth tokens without affecting the repo
# If it's a symlink from previous installations, convert it to a regular file
if [ -L ~/.npmrc ]; then
    # Preserve the content before removing the symlink
    cp ~/.npmrc ~/.npmrc.tmp
    rm ~/.npmrc
    mv ~/.npmrc.tmp ~/.npmrc
elif [ ! -f ~/.npmrc ]; then
    # File doesn't exist, create it from template
    cp "$prefix/npmrc" ~/.npmrc
fi

ln -sf $prefix/bat/config "$(bat --config-file)"
ln -sf $prefix/claude/CLAUDE.md ~/.claude/CLAUDE.md
ln -sf $prefix/claude/statusline-command.sh ~/.claude/statusline-command.sh
ln -sf $prefix/claude/themes/tokyo-night.json ~/.claude/themes/tokyo-night.json
ln -sf $prefix/cpanreporter/config.ini ~/.cpanreporter/config.ini
ln -sf $prefix/oh-my-posh/themes/local.omp.json ~/.config/oh-my-posh/themes/local.omp.json
ln -sf $prefix/claude-pulse/config.json ~/.config/claude-pulse/config.json
ln -sf $prefix/gh-dash/config.yml ~/.config/gh-dash/config.yml
ln -sf $prefix/lazygit/config.yml ~/.config/lazygit/config.yml
ln -sf $prefix/mcphub/servers.json ~/.config/mcphub/servers.json
ln -sf $prefix/nix/nix.conf ~/.config/nix/nix.conf
# Read-only so nono's save-profile prompt can't replace a symlink with a
# serialized copy that a later nono version may fail to parse.
chmod u+w ~/.config/nono/profiles
# Serena was removed in #1099; drop its now-dangling links.
rm -f ~/.config/nono/profiles/oalders-serena.json ~/.config/nono/serena_config.yml
ln -sf $prefix/nono/oalders-ansible.json ~/.config/nono/profiles/oalders-ansible.json
ln -sf $prefix/nono/oalders-chrome.json ~/.config/nono/profiles/oalders-chrome.json
ln -sf $prefix/nono/oalders-codex.json ~/.config/nono/profiles/oalders-codex.json
ln -sf $prefix/nono/oalders-core.json ~/.config/nono/profiles/oalders-core.json
ln -sf $prefix/nono/oalders-docker.json ~/.config/nono/profiles/oalders-docker.json
ln -sf $prefix/nono/oalders-fastmail-net.json ~/.config/nono/profiles/oalders-fastmail-net.json
ln -sf $prefix/nono/oalders-go.json ~/.config/nono/profiles/oalders-go.json
ln -sf $prefix/nono/oalders-hugo.json ~/.config/nono/profiles/oalders-hugo.json
ln -sf $prefix/nono/oalders-net.json ~/.config/nono/profiles/oalders-net.json
ln -sf $prefix/nono/oalders-nix.json ~/.config/nono/profiles/oalders-nix.json
ln -sf $prefix/nono/oalders-node.json ~/.config/nono/profiles/oalders-node.json
ln -sf $prefix/nono/oalders-open.json ~/.config/nono/profiles/oalders-open.json
ln -sf $prefix/nono/oalders-perl.json ~/.config/nono/profiles/oalders-perl.json
ln -sf $prefix/nono/oalders-perl-net.json ~/.config/nono/profiles/oalders-perl-net.json
ln -sf $prefix/nono/oalders-perl-test.json ~/.config/nono/profiles/oalders-perl-test.json
ln -sf $prefix/nono/oalders-playwright.json ~/.config/nono/profiles/oalders-playwright.json
ln -sf $prefix/nono/oalders-playwright-net.json ~/.config/nono/profiles/oalders-playwright-net.json
ln -sf $prefix/nono/oalders-snap.json ~/.config/nono/profiles/oalders-snap.json
ln -sf $prefix/nono/oalders-terraform.json ~/.config/nono/profiles/oalders-terraform.json
ln -sf $prefix/nono/oalders-uv.json ~/.config/nono/profiles/oalders-uv.json
ln -sf $prefix/nono/oalders.json ~/.config/nono/profiles/oalders.json
chmod a-w ~/.config/nono/profiles
ln -sf $prefix/nono/claude-settings.json ~/.config/nono/claude-settings.json
ln -sf $prefix/perlimports/perlimports.toml ~/.config/perlimports/perlimports.toml
ln -sf $prefix/config/sqlfluff ~/.config/sqlfluff/.sqlfluff
ln -sf $prefix/re.pl/repl.rc ~/.re.pl/repl.rc
ln -sf $prefix/wezterm/wezterm.lua ~/.config/wezterm/wezterm.lua
ln -sf $prefix/yamllint.yml ~/.config/yamllint/config

if is os name eq darwin; then
    ln -sf "$LINK_FLAG" $prefix/hammerspoon ~/.hammerspoon

    # Karabiner rewrites karabiner.json in place (it doesn't honor symlinks),
    # replacing our link with a real file and dropping the device keyboard_type,
    # which makes it re-prompt for the keyboard type on the next run. So seed it
    # once from the repo and let Karabiner own the live file thereafter.
    if [ ! -e ~/.config/karabiner/karabiner.json ]; then
        cp $prefix/karabiner/karabiner.json ~/.config/karabiner/karabiner.json
    fi
fi

user_dir="$HOME/Library/Application Support/Code/User"
if is os name eq darwin && [ -d "$user_dir" ]; then
    settings="$user_dir/settings.json"
    if [ ! -L "$settings" ]; then
        rm -f "$settings"
        ln -sf $prefix/vscode/user/settings.json "$settings"
    fi
fi

exit 0
