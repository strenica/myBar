#!/usr/bin/env bash
# Gives the bar a strip no window can use, by keeping a Dock of the same height underneath it.
#
# macOS reserves screen space for the Dock and the menu bar and for nothing else, so a window
# zoomed with a title-bar double-click runs to the bottom edge and covers the bar. There is no
# third-party API for the strip, so this borrows the one macOS already knows how to make: the Dock
# stays visible at the bar's height, which reserves exactly that much at the bottom of the screen,
# and the bar is drawn opaque over it.
#
# The setting is made once. Do not toggle it per window or per fullscreen transition: the Dock only
# sees a preference change when it restarts, and a strip that is taken and then told to hide can
# stay reserved with no window able to use it, which only a System Settings toggle clears.
#
# Reversible: scripts/show-dock.sh puts back what was here before, from the copy saved on the first
# run. The app itself never touches the Dock; only these scripts do.
set -euo pipefail

BACKUP="$HOME/Library/Application Support/myBar/dock-backup.sh"

# Record the "before" state once, the same copy hide-dock.sh keeps. Never overwrite one: running
# this twice must not save the borrowed state as the thing to restore.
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

# A Dock reserves its tiles plus 20 pt of chrome (measured on macOS 26: 16→36, 22→42, 28→48), so
# the bar's own height decides the tile size. 16 is the smallest tile the Dock accepts.
HEIGHT="$(defaults read dev.mybar.app barHeight 2>/dev/null | awk '{printf "%d", $1}' || true)"
HEIGHT="${HEIGHT:-40}"
TILESIZE=$((HEIGHT - 20))
if [ "$TILESIZE" -lt 16 ]; then
    TILESIZE=16
fi
EXPECTED=$(awk -v t="$TILESIZE" 'BEGIN { print t + 20 }')

defaults write com.apple.dock autohide -bool false
defaults write com.apple.dock tilesize -int "$TILESIZE"
# A reveal delay left over from hiding the Dock would be a trap the next time auto-hide comes on.
defaults delete com.apple.dock autohide-delay 2>/dev/null || true
defaults delete com.apple.dock autohide-time-modifier 2>/dev/null || true

killall Dock 2>/dev/null || true
sleep 1.5

# Read the strip back from the window server: the Dock's rounding wins over the request, and the
# bar has to fill what it actually got.
STRIP=$(osascript -l JavaScript -e \
    'ObjC.import("AppKit"); Math.round($.NSScreen.mainScreen.visibleFrame.origin.y)' 2>/dev/null || echo 0)
echo "Dock at ${TILESIZE}pt tiles: macOS reserves ${STRIP}pt at the bottom (wanted ${EXPECTED}pt)."
if [ "$STRIP" != "$EXPECTED" ]; then
    echo "warning: the Dock did not hand over the strip it was asked for; check the Dock's own size" >&2
fi
echo "Undo with scripts/show-dock.sh"
