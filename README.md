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

## Settings

Click the gear at the right end of the bar, or right-click the bar and choose **Settings…**.
Changes apply as you make them.

| Setting | Default | Effect |
| --- | --- | --- |
| Auto-hide | off | Slides the bar off the bottom edge, leaving one pixel as a hot edge to summon it. |
| Hide in fullscreen | on | Steps aside while a window fills the screen and returns when you leave. With "Reserve space for the bar" on, the borrowed strip is handed back too, so the Dock returns to its own settings, hides itself and leaves the bottom of the film alone. Browsers resize their window instead of switching Space, so this is read from the window server once a second. |
| Height | 40 pt | Bar height. |
| Keep window order fixed | on | Off, buttons follow window stacking, so the window you click jumps to the start. |
| Show window titles | on | Off, buttons are icon-only and shrink to the icon. |
| Icon size | 16 pt | Window icons, 12–24 pt. Buttons widen with them; they never outgrow the bar. |
| Maximum width | 190 pt | Upper bound for a button; longer titles truncate in the middle. |
| Keep the display awake too | off | While the cup is on, also stop the screen from sleeping. |
| Reserve space for the bar | off | Borrows the strip macOS reserves for the Dock, so a window maximized with a title-bar double-click stops at the top of the bar instead of running under it. Only the display that holds the Dock can lend its strip; on any other display this does nothing. Restarts the Dock to claim the space; your own Dock settings are restored when it is turned off or myBar quits. |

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

Covers the ordering rules: a focused window must not move, a new window is appended, a closed
one leaves the others in place.

## Maximized windows and the bar

The bar floats over other windows, so a window zoomed with a title-bar double-click uses the
whole screen and its bottom edge ends up behind the bar. macOS gives no way for a third-party
app to reserve screen space — `NSScreen.visibleFrame` belongs to the Dock and the menu bar, and
nothing else — so the only fix that makes every application stop at the bar is **Reserve space
for the bar** (off by default): the Dock is asked to take a strip exactly the bar's height, and
the bar is drawn over it. Turning it on restarts the Dock; if the Dock ever looks wrong
afterwards, toggle "Automatically hide and show the Dock" once in System Settings.

The strip can only be borrowed from the display that holds the Dock — the one with the menu
bar. On any other display macOS reserves nothing, so a zoomed window still runs under the bar
there. Two other routes were measured and do not work: resizing the window after it zooms
(Chromium reports success and ignores the call, and other apps re-apply their own zoom state)
and asking the Dock to move displays.

The borrowed strip also decides what a fullscreen app leaves behind, and the answer is that it goes
away. A fullscreen window reaches the bottom of the display, so anything drawn there — the bar, or
the Dock's own icons one window level below it — sits on the picture. While something fills the
display myBar therefore hands the Dock its settings back: the Dock hides itself again, reserves
nothing, and the bottom of the film is left alone. The strip is taken again as soon as the window
stops filling the display. The one case that does not lend is a Dock of the user's own that never
hides itself; there the strip stays covered, because a row of Dock icons on the film would be worse.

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
