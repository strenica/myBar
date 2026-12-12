#!/usr/bin/env bash
# Puts the Dock back the way scripts/hide-dock.sh found it, then restarts it so the change lands.
# With no saved copy it restores the macOS defaults: visible, 64 pt tiles, no reveal delay.
set -euo pipefail

BACKUP="$HOME/Library/Application Support/myBar/dock-backup.sh"
saved_autohide=0
saved_tilesize=64
saved_delay=""
saved_time=""

if [ -f "$BACKUP" ]; then
    # shellcheck disable=SC1090
    . "$BACKUP"
fi

# `defaults -bool` takes true/false, not 0/1: passing a number prints the usage text and fails.
if [ "${saved_autohide:-0}" = "1" ]; then
    defaults write com.apple.dock autohide -bool true
else
    defaults write com.apple.dock autohide -bool false
fi
defaults write com.apple.dock tilesize -int "${saved_tilesize:-64}"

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
echo "Dock restored (autohide=${saved_autohide:-0}, tilesize=${saved_tilesize:-64})."
