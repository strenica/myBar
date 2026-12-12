#!/usr/bin/env bash
# Starts the bar at login, and stops it doing that again.
#
# A per-user LaunchAgent rather than a login item registered from inside the app: myBar lives in this
# folder, not in /Applications, and an agent holding the absolute path is the smallest thing that
# works. The catch is the same as with the path: move the folder and the agent points at nothing —
# run install again afterwards.
set -euo pipefail
cd "$(dirname "$0")/.."

LABEL="dev.mybar.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
APP="$(pwd)/myBar.app"
DOMAIN="gui/$(id -u)"

case "${1:-install}" in
    install)
        [ -d "$APP" ] || { echo "$APP is missing — run ./build.sh first" >&2; exit 1; }
        mkdir -p "$HOME/Library/LaunchAgents"
        # `open -a` rather than the binary inside the bundle: the app is meant to be started the way
        # LaunchServices starts it, and `open` exits straight away, which leaves nothing for launchd
        # to supervise.
        cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/open</string>
        <string>-a</string>
        <string>$APP</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
</dict>
</plist>
PLIST
        launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
        launchctl bootstrap "$DOMAIN" "$PLIST"
        echo "installed: $PLIST"
        echo "runs: /usr/bin/open -a $APP at login"
        ;;
    remove)
        launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
        rm -f "$PLIST"
        echo "removed: $PLIST"
        ;;
    status)
        if [ -f "$PLIST" ]; then echo "plist:   $PLIST"; else echo "plist:   absent"; fi
        launchctl print "$DOMAIN/$LABEL" 2>/dev/null | sed -n '1,6p' || echo "not loaded"
        ;;
    *)
        echo "usage: $0 install|remove|status" >&2
        exit 2
        ;;
esac
