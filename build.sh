#!/usr/bin/env bash
# Builds myBar.app with nothing but the Command Line Tools (no Xcode project).
set -euo pipefail
cd "$(dirname "$0")"

APP="myBar.app"
BIN="$APP/Contents/MacOS/myBar"
IDENTITY="myBar Self-Signed"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# The deployment target is pinned, not inherited: this toolchain's default is newer than the OS
# it runs on (it defaults to macOS 28.0 on a 27.2 machine), and LaunchServices refuses to launch a
# binary whose minimum is above the system — `open` fails with -10825 and the bar never starts.
TARGET="$(uname -m)-apple-macos14.0"
swiftc -O -swift-version 5 -target "$TARGET" -o "$BIN" src/*.swift
cp Info.plist "$APP/Contents/Info.plist"
# The icon is drawn by scripts/make-icon.sh, not exported from a design tool. A bundle without it still
# runs, with the generic application icon everywhere — which is why the build says so rather than
# carrying on quietly.
if [ ! -f Resources/myBar.icns ]; then
    echo "Resources/myBar.icns is missing — run ./scripts/make-icon.sh" >&2
    exit 1
fi
cp Resources/myBar.icns "$APP/Contents/Resources/myBar.icns"

# Signing with the certificate keeps the designated requirement identity-based, so the
# Accessibility grant survives rebuilds. Ad-hoc is the fallback on a machine without the
# identity, at the cost of a re-grant after every build.
if security find-identity -v -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
    codesign --force --sign "$IDENTITY" "$APP" >/dev/null
else
    echo "warning: '$IDENTITY' missing (run scripts/make-signing-identity.sh) — signing ad-hoc"
    codesign --force --sign - "$APP" >/dev/null
fi

echo "built $APP"
