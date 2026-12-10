#!/usr/bin/env bash

# Keep a 2017 MacBook Pro running Ubuntu awake with the lid closed, so it can
# serve as an SSH dev box (suspend also reliably fails to wake on it).

set -eu -o pipefail

# shellcheck source=bash_functions.sh
source ~/dot-files/bash_functions.sh

if is os name ne linux; then
    exit 0
fi

if [[ $IS_SUDOER == false ]]; then
    skip_not_sudoer
    exit 0
fi

# Only apply on a MacBook (matches MacBookPro*, MacBook*, etc).
product=$(cat /sys/class/dmi/id/product_name 2>/dev/null || echo "")
if [[ $product != MacBook* ]]; then
    echo "Skip lid-nosleep.sh (not a MacBook: '$product')"
    exit 0
fi

SRC=~/dot-files/linux/lid-nosleep

# GNOME: don't suspend on lid close or battery idle.
if is there gsettings; then
    gsettings set org.gnome.settings-daemon.plugins.power lid-close-ac-action 'nothing'
    gsettings set org.gnome.settings-daemon.plugins.power lid-close-battery-action 'nothing'
    gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-type 'nothing'
fi

# logind: ignore lid switch at the system level (covers lock/login screen).
sudo mkdir -p /etc/systemd/logind.conf.d
sudo install -m 0644 "$SRC/nosleep-logind.conf" /etc/systemd/logind.conf.d/00-nosleep.conf

# Mask all sleep targets so nothing can suspend the machine.
sudo systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target

# Remove the lid-closed poweroff timer earlier versions installed.
if [[ -e /etc/systemd/system/lid-closed-poweroff.timer ]]; then
    sudo systemctl disable --now lid-closed-poweroff.timer
    sudo rm -f /etc/systemd/system/lid-closed-poweroff.{service,timer} \
        /usr/local/sbin/lid-closed-poweroff.sh /run/lid-closed-since
    sudo systemctl daemon-reload
fi

# Don't restart systemd-logind here: doing it from a running graphical
# session tears down the session bus and locks the user out of GDM until
# the next boot. The logind drop-in is read at startup, so the lid-close
# override takes effect on the next reboot.
