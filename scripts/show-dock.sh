#!/usr/bin/env bash
# Puts the Dock back the way scripts/hide-dock.sh found it, then restarts it so the change lands.
# With no saved copy every key the scripts touch is deleted, which is what a fresh Mac looks like —
# the system defaults then apply on their own.
set -euo pipefail

BACKUP="$HOME/Library/Application Support/myBar/dock-backup.sh"
# Empty means "the key was not there": a fresh Mac sets neither of these, and restoring an invented
# value leaves the Dock looking configured when it was not.
saved_autohide=""
saved_tilesize=""
saved_delay=""
saved_time=""

if [ -f "$BACKUP" ]; then
    # shellcheck disable=SC1090
    . "$BACKUP"
fi

# `defaults -bool` takes true/false, not 0/1: passing a number prints the usage text and fails.
if [ -z "$saved_autohide" ]; then
    defaults delete com.apple.dock autohide 2>/dev/null || true
elif [ "$saved_autohide" = "1" ]; then
    defaults write com.apple.dock autohide -bool true
else
    defaults write com.apple.dock autohide -bool false
fi
if [ -n "$saved_tilesize" ]; then
    defaults write com.apple.dock tilesize -int "$saved_tilesize"
else
    defaults delete com.apple.dock tilesize 2>/dev/null || true
fi

# A key that was absent before has to be absent again, or the reveal stays slow for good.
for pair in "autohide-delay:${saved_delay:-}" "autohide-time-modifier:${saved_time:-}"; do
    key="${pair%%:*}"
    value="${pair#*:}"
    if [ -n "$value" ]; then
        defaults write com.apple.dock "$key" -float "$value"
    else
        defaults delete com.apple.dock "$key" 2>/dev/null || true
    fi
done

if [ -f "$BACKUP" ]; then
    rm -f "$BACKUP"
fi

killall Dock 2>/dev/null || true
sleep 1
echo "Dock restored (autohide=${saved_autohide:-unset}, tilesize=${saved_tilesize:-unset})."
