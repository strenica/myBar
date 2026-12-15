#!/usr/bin/env bash
# What this build costs, measured the same way every time, so a change that quietly makes it heavier
# is visible. The comparison is the point, not the absolute number: same machine, same command,
# before and after.
#
#   ./scripts/bench.sh            three builds and three test runs
#   ./scripts/bench.sh --quick    one of each
#
# The budgets below were re-recorded on 2026-12-14 (macOS 27.2.1, arm64, swiftc 6.4.2). They were
# first set on 2026-12-13 at fd06c25, where the binary was 890,864 B; three modules have landed since —
# the per-application mixer (+120,832 B), the window module's own pages with the right-drag resizer
# (+49,840 B) and the pager (+69,440 B, most of it SwiftUI) — so the size ceilings start from
# 1,130,976 B rather than from the stripped build alone. The stripped build was the whole app; what is
# here now is that plus three modules, which is why the number has moved and why it is still worth
# watching: 27 % over 890,864 B for three features is the budget's business to hold, not to explain
# away.
# They stay deliberately loose. They catch the regressions this project has actually had — a whole-file
# symbol table in the binary, a system call per window in a render — not the noise of a busy machine:
# the same tree has been timed from 6.6 to 8.1 s of build and from 28.6 to 35.3 µs of render depending
# on what else was running, which is why the recorded column says roughly what the render costs rather
# than a figure. Raise a budget only with a measurement in the commit message.
#
# What it does not measure: per-event latency in the event tap, which needs Accessibility and real
# clicks, and anything on a second display. Those are in HANDOFF.md.
set -euo pipefail
cd "$(dirname "$0")/.."

RUNS=3
[ "${1:-}" = "--quick" ] && RUNS=1

# recorded 2026-12-14                   budget
BUDGET_BINARY=1250000                   # bytes, was 950,000 at fd06c25, 1,150,000 before the pager
BUDGET_BUNDLE=2100                      # KB, from du -sk, was 1,900
BUDGET_BUILD=10.0                       # seconds, median
BUDGET_TESTS=5.5                        # seconds, median
BUDGET_RENDER=45000                     # ns per items(on:) render, 40 windows

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# `time -p` writes to stderr and the command writes to stdout, so the streams are split on purpose.
seconds() {
    /usr/bin/time -p "$@" 2>&1 >/dev/null | awk '$1 == "real" { print $2 }'
}

median() {
    sort -n | awk '{ v[NR] = $1 } END { print (NR % 2) ? v[(NR + 1) / 2] : (v[NR / 2] + v[NR / 2 + 1]) / 2 }'
}

printf 'measuring…\n' >&2

: > "$WORK/build.times"
: > "$WORK/test.times"
for _ in $(seq "$RUNS"); do
    seconds ./build.sh >> "$WORK/build.times"
done
for _ in $(seq "$RUNS"); do
    seconds ./scripts/test.sh >> "$WORK/test.times"
done

BUILD=$(median < "$WORK/build.times")
TESTS=$(median < "$WORK/test.times")
BINARY=$(stat -f %z myBar.app/Contents/MacOS/myBar)
BUNDLE=$(du -sk myBar.app | awk '{ print $1 }')

# The bar's hottest render: one Bars.display per window, which is what items(on:) pays. src/Bars.swift
# is compiled with a stand-in for TaskWindow's five fields, so this needs no window server and no
# Accessibility grant. The driver is written here rather than kept as a file so it cannot drift from
# the code it measures without failing to compile.
cat > "$WORK/main.swift" <<'DRIVER'
import AppKit

struct TaskWindow {
    let id: UInt
    let title: String
    let isFrontmost: Bool
    let isMinimized: Bool
    let frame: CGRect
}

let screens = NSScreen.screens
let frames = (0..<40).map { i in
    CGRect(x: CGFloat((i % 4) * 300), y: CGFloat((i / 4) * 70), width: 280, height: 60)
}

func run() {
    for _ in 0..<200 {
        for frame in frames { _ = Bars.display(of: frame, screens: screens) }
    }
}

run()
var best = Double.infinity
for _ in 0..<7 {
    let started = DispatchTime.now().uptimeNanoseconds
    run()
    best = min(best, Double(DispatchTime.now().uptimeNanoseconds - started) / 200.0)
}
print(String(format: "%.0f", best))
DRIVER
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" -o "$WORK/render" \
    "$WORK/main.swift" src/Bars.swift
RENDER=$("$WORK/render")

thousands() {
    awk -v n="$1" 'BEGIN {
        s = n ""; out = ""
        while (length(s) > 3) { out = "," substr(s, length(s) - 2) out; s = substr(s, 1, length(s) - 3) }
        print s out
    }'
}

row() { printf '  %-16s %-12s %-12s %s\n' "$1" "$2" "$3" "$4"; }
echo
row "" "now" "budget" "recorded"
row "binary" "$(thousands "$BINARY") B" "$(thousands "$BUDGET_BINARY") B" "1,113,024 B"
row "bundle" "$(thousands "$BUNDLE") KB" "$(thousands "$BUDGET_BUNDLE") KB" "1,984 KB"
row "build" "${BUILD} s" "${BUDGET_BUILD} s" "6.6-9.0 s"
row "tests" "${TESTS} s" "${BUDGET_TESTS} s" "3.4-4.4 s"
row "render / 40" "$(thousands "$RENDER") ns" "$(thousands "$BUDGET_RENDER") ns" "about 30 us"
echo

over() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a > b) }'; }
failed=0
over "$BINARY" "$BUDGET_BINARY" && { echo "  binary is over budget"; failed=1; }
over "$BUNDLE" "$BUDGET_BUNDLE" && { echo "  bundle is over budget"; failed=1; }
over "$BUILD" "$BUDGET_BUILD" && { echo "  build is over budget"; failed=1; }
over "$TESTS" "$BUDGET_TESTS" && { echo "  tests are over budget"; failed=1; }
over "$RENDER" "$BUDGET_RENDER" && { echo "  a bar render is over budget"; failed=1; }

if [ "$failed" = 0 ]; then
    echo "  all five within budget, $RUNS run(s) each"
else
    echo
    echo "  A budget that is only slightly over is usually the machine; one that is far over is a"
    echo "  regression. Compare like with like: same machine, quiet, nothing else building."
fi
exit "$failed"
