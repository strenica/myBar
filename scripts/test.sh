#!/usr/bin/env bash
# Compiles and runs the ordering tests. No Xcode, no package manifest: the sources are handed
# to swiftc directly, the same way build.sh builds the app.
set -euo pipefail
cd "$(dirname "$0")/.."

BIN="$(mktemp -t myBarTests)"
trap 'rm -f "$BIN"' EXIT

swiftc -O -swift-version 5 -o "$BIN" Tests/main.swift src/Ordering.swift src/AX.swift src/Fullscreen.swift src/Overlap.swift
"$BIN"
