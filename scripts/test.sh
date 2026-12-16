#!/usr/bin/env bash
# Compiles and runs the ordering tests. No Xcode, no package manifest: the sources are handed
# to swiftc directly, the same way build.sh builds the app.
set -euo pipefail
cd "$(dirname "$0")/.."

BIN="$(mktemp -t myBarTests)"
trap 'rm -f "$BIN"' EXIT

TARGET="$(uname -m)-apple-macos14.0"
swiftc -Onone -swift-version 5 -target "$TARGET" -o "$BIN" Tests/main.swift src/Ordering.swift src/AppVolume.swift src/Pins.swift src/BarOrder.swift src/Access.swift src/Tray.swift src/LastWindow.swift src/ThumbnailPick.swift src/Spaces.swift src/Bars.swift src/AX.swift src/Occlusion.swift src/Zoom.swift src/Resize.swift src/Pager.swift src/BarModules.swift src/Launcher.swift src/WindowMove.swift src/SwitchStyle.swift src/SwitchOrder.swift src/WindowShot.swift src/RecentApps.swift src/Switcher.swift
"$BIN"
