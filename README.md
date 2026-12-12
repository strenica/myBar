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
- A window zoomed with a title-bar double-click stops at the bar instead of running under it
  (see [The real Dock](#the-real-dock)).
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

macOS reserves screen space for the Dock and the menu bar and for nothing else, and a window lays
itself out against that reserved frame. So the only way a zoom can be made to stop at the bar's top
edge is to have a Dock of the bar's height underneath it — that is what the bar uses:

```bash
./scripts/small-dock.sh
```

It reads the bar's height, sets the Dock's tiles so macOS reserves the same strip, and restarts the
Dock once. Measured on a 40 pt bar: the reservation becomes 40 pt (`visibleFrame` `0,40 1470x883`),
so a zoom stops on the bar's top edge. The bar is drawn opaque, so the Dock sitting there is invisible
behind it.

Make the setting once and leave it alone. The Dock only re-reads its preferences when it restarts, and
a strip that is taken and then told to hide can stay reserved with no window able to use it, which
takes a logout or a toggle in System Settings to clear. That is why neither the app nor the script
toggles the Dock per window or per full-screen transition.

If you would rather have no Dock on the screen at all — at the cost of zoomed windows running to the
bottom edge, where the bar then stands down instead of staying:

```bash
./scripts/hide-dock.sh
```

It turns on auto-hide with a reveal delay long enough that touching the bottom edge never brings the
Dock back, then restarts the Dock once. Both scripts save the settings they found to
`~/Library/Application Support/myBar/dock-backup.sh` on the first run, and

```bash
./scripts/show-dock.sh
```

puts them back and restarts the Dock again. No saved copy means the macOS defaults: visible, 64 pt
tiles, no delay. myBar itself never reads or writes `com.apple.dock` — only these scripts do, and only
when you run them. The Dock has to stay at the bottom edge and on the display the bar is on: that is
the only place macOS reserves, and Cmd+Tab, Mission Control, Spaces and the minimize target stay with
Dock.app no matter what.

## Settings

Click the gear at the right end of the bar, or right-click the bar and choose **Settings…**.
Changes apply as you make them.

| Setting | Default | Effect |
| --- | --- | --- |
| Auto-hide | off | Slides the bar off the bottom edge, leaving one pixel as a hot edge to summon it. |
| Step aside when covered | on | Stands down while any window is drawn over the bar's strip — a film, a full-screen browser tab, a window zoomed to the bottom edge on a display where nothing is reserved — and returns when the strip is clear. Nothing else is touched: the Dock keeps its own settings. Browsers resize their window instead of switching Space, so this is read from the window server three times a second. |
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

A window zoomed with a title-bar double-click lays itself out against the frame macOS reserves for
the Dock and the menu bar, and no third-party app can add to that frame. So the bar does not push
windows around: it lives inside a strip of the Dock's making (`scripts/small-dock.sh`), and a zoom
stops on its top edge.

Measured on macOS 26 with a 40 pt bar: the reservation is 40 pt (`visibleFrame` `0,40 1470x883`), and
a real title-bar double-click on a Terminal window landed it at `0,33 1469x874` — bottom edge at
y=49, above the strip, with the bar still on screen.

Resizing the window out of the bar afterwards does not work, and was measured: a window that is
already zoomed refuses the new size (Helium/Chromium accepted the write and stayed 923 pt tall
through every sample for three seconds), while a plain resize of the same window holds. Browsing
code that tries again is wasted effort.

Where nothing is reserved — a second display, or the Dock hidden with `scripts/hide-dock.sh` — the
same zoom runs to the bottom edge, and the bar stands down instead of staying, which is the
**Step aside when covered** setting. A fullscreen Space and a browser's video fullscreen (a window
resize with no Space of its own) always behave that way, reservation or not.

Earlier versions had the app itself borrow the Dock's strip, restarting the Dock to claim it and to
give it back. That is the part that is not survivable: a strip that is taken and then told to hide
stays reserved, twice leaving a dead strip no window could use and the bar parked at `x = -1319`.
So the app still keeps no code path that touches `com.apple.dock`; the strip is set once by a script,
which never toggles it per window or per full-screen transition.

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
