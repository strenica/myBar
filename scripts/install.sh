#!/usr/bin/env bash
# One command from a clone to a bar: build it, start it at login, take the Dock off the screen.
#
# The steps were four commands spread over two scripts and a launchd agent, and doing them out of
# order is what leaves a bar that is installed but not running, or running but covered by the Dock.
# This runs them in the order that works and says what it did.
#
#   ./scripts/install.sh              build if needed, install the login item, hide the Dock, start it
#   ./scripts/install.sh --keep-dock   same, but leave the real Dock where it is
#   ./scripts/install.sh --no-launch    set it up but do not start it now
#   ./scripts/install.sh --force-build  rebuild even when myBar.app is newer than every source
#
# Reversible: ./scripts/uninstall.sh takes it all off again, and its settings-file section exports
# the settings first if you want them back afterwards.
set -euo pipefail
cd "$(dirname "$0")/.."

KEEP_DOCK=0
NO_LAUNCH=0
FORCE_BUILD=0
for arg in "$@"; do
    case "$arg" in
        --keep-dock) KEEP_DOCK=1 ;;
        --no-launch) NO_LAUNCH=1 ;;
        --force-build) FORCE_BUILD=1 ;;
        -h|--help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "unknown option: $arg (try --help)" >&2; exit 2 ;;
    esac
done

# MARK: build, but only when something moved

needs_build() {
    [ -d myBar.app ] || return 0
    [ "$FORCE_BUILD" = 1 ] && return 0
    # Newer source, newer script, or a changed Info.plist: anything that ends up inside the bundle or
    # decides how it is built.
    local newer
    newer=$(find src Resources Info.plist build.sh -newer myBar.app 2>/dev/null | head -1)
    [ -n "$newer" ]
}

if needs_build; then
    echo "building…"
    ./build.sh | tail -2
else
    echo "myBar.app is up to date (--force-build rebuilds anyway)"
fi

codesign --verify --strict myBar.app >/dev/null 2>&1 || {
    echo "myBar.app does not verify — rebuilding" >&2
    ./build.sh | tail -2
}

# MARK: the login item (this also starts it, because the agent has RunAtLoad)

echo
./scripts/login-item.sh install

# MARK: the Dock, which owns the strip the bar wants

echo
if [ "$KEEP_DOCK" = 1 ]; then
    echo "leaving the Dock alone (--keep-dock)"
else
    ./scripts/hide-dock.sh | tail -1
fi

# MARK: make sure it is on the screen now

echo
if pgrep -f "myBar.app/Contents/MacOS/myBar" >/dev/null 2>&1; then
    echo "running: $(pgrep -f 'myBar.app/Contents/MacOS/myBar' | head -1)"
elif [ "$NO_LAUNCH" = 1 ]; then
    echo "not started (--no-launch)"
else
    open ./myBar.app
    sleep 1
    if pgrep -f "myBar.app/Contents/MacOS/myBar" >/dev/null 2>&1; then
        echo "started: $(pgrep -f 'myBar.app/Contents/MacOS/myBar' | head -1)"
    else
        echo "could not start it — check Console, or run ./myBar.app/Contents/MacOS/myBar by hand" >&2
        exit 1
    fi
fi

echo
echo "installed. Settings… is on the gear at the right end of the bar."
echo "Undo with ./scripts/uninstall.sh (add --stock-dock to hand the Dock back to macOS as well)."
