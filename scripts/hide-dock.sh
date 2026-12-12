#!/usr/bin/env bash
# Takes the Dock off the screen: hidden, and with a reveal delay so long that touching the bottom
# edge does not bring it back — that edge is where myBar's own bar sits, and a Dock tile showing
# through the bar (or reacting to a click meant for the bar) is exactly what this avoids.
#
# Reversible: scripts/show-dock.sh restores what was here before, from a copy saved on the first
# run. The app itself never touches the Dock; only these two scripts do.
set -euo pipefail

BACKUP="$HOME/Library/Application Support/myBar/dock-backup.sh"

# Record the "before" state once. Running this twice must not save the hidden state as the thing
# to restore.
if [ ! -f "$BACKUP" ]; then
    mkdir -p "$(dirname "$BACKUP")"
    {
        # Empty means the key was not there at all. A fresh Mac has neither autohide nor tilesize
        # set, and writing 0/64 back would leave the domain looking like someone had configured it.
        echo "saved_autohide=$(defaults read com.apple.dock autohide 2>/dev/null || true)"
        echo "saved_tilesize=$(defaults read com.apple.dock tilesize 2>/dev/null || true)"
        echo "saved_delay=$(defaults read com.apple.dock autohide-delay 2>/dev/null || true)"
        echo "saved_time=$(defaults read com.apple.dock autohide-time-modifier 2>/dev/null || true)"
    } >"$BACKUP"
    echo "saved the current Dock settings to $BACKUP"
fi

defaults write com.apple.dock autohide -bool true
# 100000 seconds: the reveal never completes. A plain auto-hide still shows the Dock when the
# pointer reaches the bottom edge, which is under the bar.
defaults write com.apple.dock autohide-delay -float 100000
# And when it is asked to come back for any other reason, it arrives without a slow slide.
defaults write com.apple.dock autohide-time-modifier -float 0.15

killall Dock 2>/dev/null || true
sleep 1
echo "Dock hidden. Undo with scripts/show-dock.sh"
