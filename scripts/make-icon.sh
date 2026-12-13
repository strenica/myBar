#!/usr/bin/env bash
# Draws myBar's icon and packs it into Resources/myBar.icns.
#
# The icon is not a hand-exported file: scripts/make-icon.swift holds the geometry and every size is
# drawn from it, so a change to the shape is a change to one file and `git diff` on a PNG is never the
# only record of what the icon looks like.
set -euo pipefail
cd "$(dirname "$0")/.."

TARGET="$(uname -m)-apple-macos14.0"
WORK="$(mktemp -d -t myBarIcon)"
trap 'rm -rf "$WORK"' EXIT

swiftc -O -swift-version 5 -target "$TARGET" -o "$WORK/make-icon" scripts/make-icon.swift
"$WORK/make-icon" "$WORK/myBar.iconset"

mkdir -p Resources
iconutil -c icns "$WORK/myBar.iconset" -o Resources/myBar.icns
echo "wrote Resources/myBar.icns ($(du -h Resources/myBar.icns | cut -f1))"
