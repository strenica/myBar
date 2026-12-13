#!/usr/bin/env bash
# Takes myBar off this Mac and puts the Dock back.
#
# Uninstalling a bar is not one file. A LaunchAgent starts it, a settings domain holds what it looked
# like, a snapshot holds what the Dock looked like before it was hidden, a built app is what runs, and
# a self-signed certificate is what the Accessibility grant survives rebuilds on. This is the one
# command that knows all of them.
#
# What it cannot do is revoke the Accessibility grant. TCC has no supported command line, and the
# database that holds it must not be edited by hand, so the script opens the pane where the row is
# and says what to click.
#
#   ./scripts/uninstall.sh                stop the bar, remove the login item, put the Dock back the
#                                         way myBar found it, delete the settings and the snapshot
#   ./scripts/uninstall.sh --stock-dock    the same, but give the Dock back to macOS — the keys the
#                                         scripts set are deleted and the system's own defaults
#                                         apply — instead of the state saved before the Dock was
#                                         first hidden
#   ./scripts/uninstall.sh --all           the same, and delete the built myBar.app, the certificate
#                                         and the signing keypair as well
#   ./scripts/uninstall.sh --dry-run       print every step and change nothing
#
# The repository is never touched, with or without --all: it holds the source, and deleting the
# source of a program is not something an uninstaller should decide. Nothing here needs sudo — every
# path is inside the user's own home or the login keychain.
set -euo pipefail
cd "$(dirname "$0")/.."

LABEL="dev.mybar.app"
DOMAIN="gui/$(id -u)"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SUPPORT="$HOME/Library/Application Support/myBar"
SIGNING="$HOME/.mybar-signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
IDENTITY="myBar Self-Signed"

DRY=0
STOCK_DOCK=0
REMOVE_ALL=0
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY=1 ;;
        --stock-dock) STOCK_DOCK=1 ;;
        --all) REMOVE_ALL=1 ;;
        -h|--help)
            sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "unknown option: $arg (try --help)" >&2
            exit 2
            ;;
    esac
done

if [ "$DRY" = 1 ]; then
    echo "dry run — nothing will be changed."
    echo
fi

# Runs a command, or prints it. `rm -rf` and `launchctl` go through here so a dry run cannot touch
# anything by accident.
run() {
    if [ "$DRY" = 1 ]; then
        printf '  would: %s\n' "$*"
    else
        "$@"
    fi
}

say() { echo "$*"; }

# MARK: the bar itself

if launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    say "stopping the bar and unloading the agent"
    run launchctl bootout "$DOMAIN/$LABEL"
elif pgrep -f "myBar.app/Contents/MacOS/myBar" >/dev/null 2>&1; then
    # Started by hand rather than by launchd; Quit leaves it running, so it has to be signalled.
    say "stopping a bar that launchd did not start"
    if [ "$DRY" = 1 ]; then
        printf '  would: pkill -f %s\n' "myBar.app/Contents/MacOS/myBar"
    else
        pkill -f "myBar.app/Contents/MacOS/myBar" || true
    fi
else
    say "the bar is not running and the agent is not loaded"
fi

# ⌘⇥ is the one piece of system state the bar can change — the switcher takes the system's own binding
# while it owns that chord, and the hotkey outlives the process unless something puts it back. Doing it
# before the app is deleted is the last chance, and the app can do it in one call.
BAR_APP="/Applications/myBar.app"
[ -d "$BAR_APP" ] || BAR_APP="$(cd "$(dirname "$0")/.." && pwd)/myBar.app"
if [ -x "$BAR_APP/Contents/MacOS/myBar" ]; then
    say "giving ⌘⇥ back to macOS"
    run "$BAR_APP/Contents/MacOS/myBar" --enable-app-switcher
else
    say "no app to hand ⌘⇥ back with — if ⌘⇥ does nothing, log out and back in"
fi

if [ -f "$PLIST" ]; then
    say "removing the login item"
    run rm -f "$PLIST"
else
    say "no login item to remove"
fi

# MARK: the Dock

if [ "$STOCK_DOCK" = 1 ]; then
    # Deleting, not writing. A fresh Mac has none of these keys, and the value it would get by
    # default is not a constant: a clean macOS 26 guest had `tilesize` 128, so the 64 this used to
    # write was a guess that resized the Dock on a machine whose own default was something else.
    say "giving the Dock back to macOS"
    for key in autohide tilesize autohide-delay autohide-time-modifier; do
        if [ "$DRY" = 1 ]; then
            printf '  would: defaults delete com.apple.dock %s\n' "$key"
        else
            defaults delete com.apple.dock "$key" 2>/dev/null || true
        fi
    done
    if [ "$DRY" = 1 ]; then
        printf '  would: killall Dock\n'
    else
        killall Dock 2>/dev/null || true
    fi
elif [ -f "$SUPPORT/dock-backup.sh" ]; then
    say "putting the Dock back the way myBar found it"
    run ./scripts/show-dock.sh
else
    say "no Dock snapshot: leaving the Dock alone"
    say "  (if it is still hidden, ./scripts/show-dock.sh brings it back, or run this with --stock-dock)"
fi

# MARK: settings and leftovers

say "deleting the settings domain"
if [ "$DRY" = 1 ]; then
    printf '  would: defaults delete %s\n' "$LABEL"
    printf '  would: rm -f %s\n' "$HOME/Library/Preferences/$LABEL.plist"
else
    defaults delete "$LABEL" 2>/dev/null || true
    # `defaults delete` empties the domain; cfprefsd then writes the empty domain back out as a
    # 42-byte plist, so the file outlives the last setting. Measured in a clean macOS 26 guest.
    rm -f "$HOME/Library/Preferences/$LABEL.plist"
fi

if [ -d "$SUPPORT" ]; then
    say "removing $SUPPORT"
    run rm -rf "$SUPPORT"
fi

# MARK: the app, the certificate, the keypair

if [ "$REMOVE_ALL" = 1 ]; then
    if [ -d myBar.app ]; then
        say "deleting the built app"
        run rm -rf myBar.app
    fi

    # Both of these ask for authorisation, and over SSH or in a background shell there is nothing to
    # ask: the call fails and, under `set -e`, used to take the rest of the uninstall with it — the
    # keypair stayed behind and the "still to do" list never printed. A failure here is reported and
    # stepped over instead.
    if [ -f "$SIGNING/cert.pem" ]; then
        # No -d: make-signing-identity.sh trusts it in the user domain, not the admin one.
        say "removing the certificate's trust setting"
        if [ "$DRY" = 1 ]; then
            printf '  would: security remove-trusted-cert %s\n' "$SIGNING/cert.pem"
        elif ! security remove-trusted-cert "$SIGNING/cert.pem"; then
            say "  could not — that needs an authorisation click. Keychain Access → login → Certificates,"
            say "  or run this from a Terminal you can click in."
        fi
    fi

    if security find-identity -v -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
        say "deleting the signing identity from the login keychain"
        if [ "$DRY" = 1 ]; then
            printf '  would: security delete-identity -c %s %s\n' "$IDENTITY" "$KEYCHAIN"
        elif ! security delete-identity -c "$IDENTITY" "$KEYCHAIN"; then
            say "  could not — that needs an authorisation click. Keychain Access → login → My Certificates,"
            say "  select $IDENTITY and delete it."
        fi
    else
        say "no signing identity to delete"
    fi

    if [ -d "$SIGNING" ]; then
        say "removing the signing keypair"
        run rm -rf "$SIGNING"
    fi
else
    say "keeping the built app, the certificate and the keypair — add --all to remove them"
fi

say ""

# MARK: what is left

cat <<'LEFT'
Still to do by hand, because no supported command line reaches it:

  Accessibility   System Settings → Privacy & Security → Accessibility.
                  Select myBar and press −. The entry stays in the list until it is removed there,
                  even after the app is gone — macOS keeps the grant and shows a row for a process
                  that no longer exists.

Nothing else was written outside this folder: the bar keeps no launch daemon, no helper, no
system extension and no privileged helper, and it never edited com.apple.dock itself.

LEFT

if [ "$DRY" = 1 ]; then
    echo "dry run — the commands above were printed, not run."
fi
