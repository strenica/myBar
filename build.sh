#!/usr/bin/env bash
# Builds myBar.app with nothing but the Command Line Tools (no Xcode project).
set -euo pipefail
cd "$(dirname "$0")"

APP="myBar.app"
BIN="$APP/Contents/MacOS/myBar"
IDENTITY="myBar Self-Signed"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -swift-version 5 -o "$BIN" src/*.swift
cp Info.plist "$APP/Contents/Info.plist"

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
