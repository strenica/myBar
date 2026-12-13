#!/usr/bin/env bash
# Starts the bar at login, and stops it doing that again.
#
# A per-user LaunchAgent rather than a login item registered from inside the app: myBar lives in this
# folder, not in /Applications, and an agent holding the absolute path is the smallest thing that
# works. The catch is the same as with the path: move the folder and the agent points at nothing —
# run install again afterwards.
#
# The agent runs the binary itself, not `open -a`, because launchd can only supervise what it
# starts: with the binary as the job, a crash brings the bar back (a bar that is gone is a bar you
# cannot use), while Quit still exits 0 and leaves it quit.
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
        BIN="$APP/Contents/MacOS/myBar"
        cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$BIN</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <!-- Always: a bar that is gone is a bar you cannot use, and a clean exit is not a promise of a
         better one. Quit unloads this job first, which is what makes quitting stick. -->
    <key>KeepAlive</key>
    <true/>
    <!-- Short enough that a crash is a blink, long enough that a crash loop is not a fork bomb. -->
    <key>ThrottleInterval</key>
    <integer>5</integer>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
</dict>
</plist>
PLIST
        launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
        # launchd refuses a bootstrap that arrives while the old job is still going away, with a
        # bare "Input/output error", so give it a few tries.
        loaded=""
        for _ in 1 2 3 4 5 6; do
            if launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null; then loaded=yes; break; fi
            sleep 0.5
        done
        if [ -z "$loaded" ]; then
            echo "could not load the agent; run: launchctl bootstrap $DOMAIN $PLIST" >&2
            exit 1
        fi
        echo "installed: $PLIST"
        echo "runs: $APP/Contents/MacOS/myBar at login, and again if it crashes"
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
