# myBar

A bar for macOS that gives every window its own button, along the bottom edge of the screen.

The built-in Dock groups windows by application, so two Terminal windows share one icon. myBar
does the opposite: every window gets a button showing its title, with the focused window
highlighted and minimized ones dimmed.

## What it does

- A 40pt bar across the bottom of the screen, above the Dock, on every Space.
- One button per window: application icon, window title, accent highlight when focused.
- Buttons fill the bar's height, so the whole strip is clickable, not just the text line.
- Click a button to focus that window — unminimizing it first if needed.
- Middle-click a button to close the window. Right-click for Minimize / Close.
- Buttons stay where they are: focusing a window does not move it to the start of the bar.
- A cup at the right end keeps the Mac awake: click it to toggle, right-click for 5, 10, 15,
  20, 30 or 60 minutes, or until you turn it off. The minutes left show beside it.
- Visible all the time by default; auto-hide is optional.
- Steps aside while a window fills the screen — a film, a browser tab gone full screen — and
  comes back when you leave.
- No Dock icon, no menu bar. Right-click the empty part of the bar for settings and Quit.

## Requirements

- macOS 14 or newer.
- Command Line Tools (`xcode-select --install`). A full Xcode install is not needed — there is
  no project file, `build.sh` calls `swiftc` directly.
- **Accessibility permission**, for reading and controlling other applications' windows.

## Build and run

```bash
./build.sh          # produces myBar.app in this directory
open ./myBar.app
```

On first launch the bar shows a permission row: click **Open Settings**, then switch myBar on
under Privacy & Security → Accessibility. Without the grant the bar has nothing to list.

## The real Dock

macOS gives the Dock the bottom strip and will not let another app reserve it, so the Dock draws in
the same place as the bar: its tiles show through the material, and a click on the bar's empty area
can land on them. To take the Dock off the screen:

```bash
./scripts/hide-dock.sh
```

It turns on auto-hide with a reveal delay long enough that touching the bottom edge never brings the
Dock back, then restarts the Dock once. The settings it found are saved to
`~/Library/Application Support/myBar/dock-backup.sh` on the first run, and

```bash
./scripts/show-dock.sh
```

puts them back and restarts the Dock again. No saved copy means the macOS defaults: visible, 64 pt
tiles, no delay. myBar itself never reads or writes `com.apple.dock` — only these two scripts do, and
only when you run them.

## Settings

Click the gear at the right end of the bar, or right-click the bar and choose **Settings…**.
Changes apply as you make them.

| Setting | Default | Effect |
| --- | --- | --- |
| Auto-hide | off | Slides the bar off the bottom edge, leaving one pixel as a hot edge to summon it. |
| Step aside when covered | on | Stands down while any window is drawn over the bar's strip — a film, a full-screen browser tab, a window zoomed to the bottom edge — and returns when the strip is clear. Nothing else is touched: the Dock keeps its own settings. Browsers resize their window instead of switching Space, so this is read from the window server three times a second. |
| Height | 40 pt | Bar height. |
| Keep window order fixed | on | Off, buttons follow window stacking, so the window you click jumps to the start. |
| Show window titles | on | Off, buttons are icon-only and shrink to the icon. |
| Icon size | 16 pt | Window icons, 12–24 pt. Buttons widen with them; they never outgrow the bar. |
| Maximum width | 190 pt | Upper bound for a button; longer titles truncate in the middle. |
| Keep the display awake too | off | While the cup is on, also stop the screen from sleeping. |

Settings persist in the app's defaults domain:

```bash
defaults read dev.mybar.app
defaults write dev.mybar.app keepWindowOrder -bool false
```

## Diagnostics

To print the window list the way the app sees it (useful when the bar looks wrong):

```bash
open -n ./myBar.app --env MYBAR_DUMP=/tmp/mybar.txt --args --dump
cat /tmp/mybar.txt
```

## Getting the real Dock out of the way

myBar does not and cannot replace the Dock — it only draws over it, so the two overlap at the
bottom edge. The system Dock has to be hidden separately:

```bash
defaults write com.apple.dock autohide -bool true
killall Dock
```

`autohide-delay` / `autohide-time-modifier` make it slower to appear if you want to hide it more
aggressively. Note that Cmd+Tab, Mission Control, Spaces and the minimize target stay with
Dock.app regardless.

## Signing

`build.sh` signs with a local self-signed certificate, `myBar Self-Signed`, created by
`scripts/make-signing-identity.sh`. This matters: an ad-hoc signature (`codesign -s -`) makes
the app's designated requirement a hash of the binary, so the Accessibility grant dies on every
rebuild. With the certificate the requirement is `identifier "dev.mybar.app" and certificate
leaf = H"…"`, which survives rebuilds.

Without the certificate `build.sh` falls back to ad-hoc signing and prints a warning; the app
then needs its permission re-granted after each build.

## Tests

```bash
./scripts/test.sh
```

Covers the ordering rules — a focused window must not move, a new window is appended, a closed one
leaves the others in place — and the rule that takes the bar off the screen: anything drawn over its
strip wins, while a window that stops at the strip's top edge does not.

## Maximized windows and the bar

The bar floats over other windows, so a window zoomed with a title-bar double-click uses the whole
screen and its bottom edge ends up behind the bar. macOS gives no way for a third-party app to
reserve screen space: `NSScreen.visibleFrame` belongs to the Dock and the menu bar, and nothing else.

myBar used to borrow the Dock's strip for that — set the Dock to stay visible at the bar's height
and draw over it — and it is not survivable on macOS 26. Once the strip is taken, macOS keeps
reserving it long after the Dock has been told to hide: measured with the Dock running and
`autohide = 1`, the reservation stayed at 42 pt through repeated restarts, and it only clears by
toggling "Automatically hide and show the Dock" in System Settings. Twice that turned into a stuck
desktop — a dead strip no window could use, the bar parked at `x = -1319` with a fragment of it on
screen, and the Dock's own placement out of step with the screen. So myBar does not touch the Dock at
all any more: no borrowing, no restarts, no writes to `com.apple.dock`.

What is left is a single rule, and it needs no reservation: the bar stands down while anything is
drawn over the strip it occupies, and comes back when the strip is clear. A fullscreen Space, a
browser's video fullscreen (which is only a window resize) and a window zoomed to the bottom edge all
count. Where the Dock happens to reserve its own strip, a zoom stops above the bar and the bar stays —
so the same rule gives the good outcome on both kinds of display.

## Known limits

- Other applications' menu bar items cannot be read or re-hosted, so there is no system tray.
- The window manager cannot be hooked: no window rules, tiling or snapping.
- Window thumbnails on hover need Screen Recording permission and are not implemented yet.

## Source map

| File | Purpose |
| --- | --- |
| `src/main.swift` | Entry point, `--dump` mode, panel lifetime, show/hide, settings reactions |
| `src/Panel.swift` | The non-activating `NSPanel`, its tracking area, geometry |
| `src/AX.swift` | Accessibility window enumeration and the focus/minimize/close actions |
| `src/BarModel.swift` | Polling and workspace notifications, diffing the window list |
| `src/BarView.swift` | SwiftUI bar, task buttons, gear button, context menu |
| `src/Ordering.swift` | Fixed task-button order |
| `src/Settings.swift` | Persisted preferences |
| `src/SettingsView.swift` | The settings form |
| `src/SettingsWindow.swift` | The settings window |
