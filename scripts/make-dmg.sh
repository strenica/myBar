#!/usr/bin/env bash
# Builds the disk image: the app, an Applications shortcut, and the two commands a copy of myBar
# cannot carry inside itself.
#
# What a DMG can do is put the app somewhere the Finder makes obvious — one window, the app on the
# left, the Applications folder on the right — and that is how a Mac app is installed. What it cannot
# do is the rest of it: the login item is a LaunchAgent this repository writes with
# scripts/login-item.sh, and taking the Dock off the screen is scripts/hide-dock.sh. The app keeps no
# code path that touches com.apple.dock on purpose, so those two steps come along as double-clickable
# commands instead of being run behind the user's back.
#
#   ./scripts/make-dmg.sh              → dist/myBar-<version>.dmg
#   ./scripts/make-dmg.sh --open       mounts it afterwards, so it can be looked at
#
# Not notarised: signing with the self-signed identity makes the app valid for Gatekeeper on this
# machine but not for anyone else. A download from the internet will be quarantined and refused until
# the image is signed with a Developer ID certificate and notarised by Apple ($99/year) — see the
# README. The script says so rather than pretending the DMG is ready to hand out.
set -euo pipefail
cd "$(dirname "$0")/.."

OPEN_AFTER=0
for arg in "$@"; do
    case "$arg" in
        --open) OPEN_AFTER=1 ;;
        -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "unknown option: $arg (try --help)" >&2; exit 2 ;;
    esac
done

VERSION=$(plutil -extract CFBundleShortVersionString raw Info.plist)
VOLUME="myBar $VERSION"
DMG="dist/myBar-$VERSION.dmg"

# The image carries a signed app, so build first when the bundle is missing or stale.
if [ ! -d myBar.app ] || [ -n "$(find src Resources Info.plist build.sh -newer myBar.app 2>/dev/null | head -1)" ]; then
    ./build.sh
fi
codesign --verify --strict myBar.app >/dev/null 2>&1 || {
    echo "myBar.app does not verify — rebuilding" >&2
    ./build.sh
}

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R myBar.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"

cat > "$STAGE/Install at login.command" <<'COMMAND'
#!/bin/bash
# Starts myBar at login, and again if it crashes — the same LaunchAgent scripts/login-item.sh writes,
# for a copy of the app that no longer has this repository beside it.
set -euo pipefail
LABEL="dev.mybar.app"
APP="/Applications/myBar.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

if [ ! -d "$APP" ]; then
    echo "Copy myBar.app into /Applications first, then run this again."
    echo
    read -r -p "Press return to close."
    exit 1
fi

mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$APP/Contents/MacOS/myBar</string>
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
# Retried, and the failure is reported: the old loop ended on `sleep`, so six failures still printed
# that the bar now starts at login.
loaded=""
for _ in 1 2 3 4 5 6; do
    if launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null; then loaded=yes; break; fi
    sleep 0.5
done
if [ -z "$loaded" ]; then
    echo "could not load the login agent. Run: launchctl bootstrap $DOMAIN $PLIST" >&2
    read -r -p "Press return to close."
    exit 1
fi
echo "myBar now starts at login and after a crash."
echo "Undo: launchctl bootout $DOMAIN/$LABEL; rm \"$PLIST\""
echo
read -r -p "Press return to close."
COMMAND

cat > "$STAGE/Hide the Dock.command" <<'COMMAND'
#!/bin/bash
# The bar wants the bottom strip, and the Dock owns it. This hides the Dock until the pointer reaches
# the very bottom edge, with a reveal delay so long that it never gets there.
set -euo pipefail
defaults write com.apple.dock autohide -bool true
defaults write com.apple.dock autohide-delay -float 100000
defaults write com.apple.dock autohide-time-modifier -float 0.15
killall Dock 2>/dev/null || true
echo "Dock hidden."
echo "Undo: defaults delete com.apple.dock autohide; killall Dock"
echo
read -r -p "Press return to close."
COMMAND

chmod +x "$STAGE/Install at login.command" "$STAGE/Hide the Dock.command"

cat > "$STAGE/Read me.txt" <<'TEXT'
myBar — one button per window, along the bottom edge of the screen.

INSTALL
  1. Drag myBar.app into the Applications folder beside it.
  2. Open it. This build is signed with a self-signed certificate rather than an Apple Developer ID,
     so macOS will refuse the first launch: right-click the app, choose Open, then Open again in the
     dialog — or allow it in System Settings → Privacy & Security. (A notarised build does not need
     this step; see the README.)
  3. The bar appears at the bottom of the screen and asks for Accessibility — click "Open Settings" on
     the bar and switch myBar on there. Without it the bar has nothing to list.
  4. Double-click "Install at login.command" to start it at login and restart it if it crashes.
  5. Double-click "Hide the Dock.command" if you want the bottom strip for the bar. It hides the
     Dock; the way back is written at the end of that script.

USING IT
  Click a button to bring that window forward; clicking the window you are already looking at sends
  it away. Middle-click closes a window. Right-click a button for Minimize / Close / Pin. Drag a
  button to reorder the bar. The gear at the right end opens settings; the cup keeps the Mac awake.
  Right-click the empty part of the bar for Settings… and Quit.

SETTINGS
  Settings → About → Export… writes everything — switches, pins, the order of the bar — to one file,
  and Import… reads it back on another Mac.

UNDO
  Quit the bar from its right-click menu, drag it out of Applications, and remove the login item with
  the command at the end of "Install at login.command". The Dock line is at the end of the other one.
TEXT

mkdir -p dist
rm -f "$DMG"
hdiutil create -quiet -volname "$VOLUME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"

echo "wrote $DMG ($(du -h "$DMG" | cut -f1))"
# `codesign ... | grep -q` is not usable here: grep exits at the first match, codesign dies of
# SIGPIPE, and pipefail turns a successful match into a false condition.
SIGNATURE=$(codesign -dvv myBar.app 2>&1 || true)
case "$SIGNATURE" in
    *"Authority=myBar Self-Signed"*)
        echo "signed with the self-signed identity: fine for a Mac that trusts that certificate,"
        echo "refused by Gatekeeper anywhere else until the app is signed with a Developer ID and"
        echo "notarised. See the README before handing this file to anyone."
        ;;
esac

if [ "$OPEN_AFTER" = 1 ]; then
    hdiutil attach -quiet "$DMG"
    open "/Volumes/$VOLUME"
    echo "mounted at /Volumes/$VOLUME"
fi
