# myBar

A bar for macOS that gives every window its own button, along the bottom edge of the screen.

The built-in Dock groups windows by application, so two Terminal windows share one icon. myBar
does the opposite: every window gets a button showing its title, with the focused window
highlighted and minimized ones dimmed.

## What it does

- A 40pt bar across the bottom of the screen, above the Dock, on every Space.
- One button per window: application icon, window title, accent highlight when focused. Windows of
  one application sit together by default; **Group windows by application** in settings turns that
  off, and then every window gets its own button and its own drag.
- Buttons fill the bar's height, so the whole strip is clickable, not just the text line.
- Click a button to bring that window forward. Clicking the window you are already looking at sends
  it away instead, and a minimized window always comes back — off by a switch on the Buttons page.
- Middle-click a button to close the window. Right-click for Minimize / Close.
- **Pin an application** (right-click a button → Pin): it keeps a place in the bar, running or not.
  Running, its windows stay exactly as they are, drawn in the pin colour; not running, it is the
  application icon alone and clicking it starts the application. Right-click it to unpin; the colour
  is a wheel in settings. Pinning never moves a button: the place it already had is the place it
  keeps.
- **Drag any button to reorder the bar**, pinned or not, across a pin boundary or not. The button
  lifts with the pointer and the others make room as you cross the next one's middle; drop it on the
  empty part of the bar to put it last. Nothing hangs in the air when you let go — the drag is drawn
  by the bar itself, not by macOS's drag session — and the order is remembered (`barOrder`), so
  buttons stay put when a window is focused, when an application quits and when the bar restarts.
- **Rest the pointer on a button** and a card appears above the bar with that window's picture and
  title (`showThumbnails`, off by default, after a delay you pick). The picture needs the **Screen
  Recording** permission; until it is granted the card still names the window, so the switch does
  something either way. Nothing is recorded — one frame is asked for while the pointer is still.
- **A running application with no window** sits in a tray at the right end, left of the cup, icon
  only: close a window and its application stays reachable instead of being invisible until you press
  ⌘Tab. Click it to bring the application forward; right-click for Activate / Pin / Quit. Pinning from
  here is the way to pin an application that has no button to right-click. Finder is left out unless
  **Include Finder** is on, because it always runs with no windows. **Collapse the tray into a ▴
  menu** turns the icons into one arrow that lists them, with Pin and Quit one level down.
- **The desktop you are on is the desktop the bar describes.** macOS reports only the windows of
  the Space in front, so switching desktop switches the buttons with it. What macOS cannot say is
  that an application working on another desktop still has a window at all, so such an application
  sits in the tray as if it had nothing open. **Only this desktop** (off by default) closes that gap:
  with it on, an application whose windows are all elsewhere is left off the bar entirely until you
  switch to it, buttons and tray alike.
- **A bar on every display** (off by default): one strip per screen. Each bar shows the windows of its
  own display — the bar on a second screen has no button for a window on the first one — and a switch
  puts every window on every bar instead. A click still brings its window forward on the display the
  window is on, the double-click rule stops each window at the bar on its own screen, and "when
  covered" is decided display by display, so a film filling one screen leaves the other bar alone. The
  preview card opens above the bar the pointer is actually on. A window that cannot be placed keeps
  its button on every bar.
- **Quit an app when its last window closes** (off by default): closing the last window of an
  application ends the application, so it does not sit in the tray. Two sources have to agree before
  anything is ended — Accessibility reports no window and the window server draws none — and only for
  an application the bar watched lose a window, so something that keeps a palette or a hidden panel is
  never touched.
- A cup at the right end keeps the Mac awake **and the screen on**: click it to toggle, right-click
  for 5, 10, 15, 20, 30 or 60 minutes, or until you turn it off. The minutes left show beside it.
  It holds `PreventUserIdleSystemSleep` and `PreventUserIdleDisplaySleep` — `caffeinate -i -d` — and
  the assertions belong to myBar, so quitting releases them.
- Visible all the time by default; auto-hide is optional.
- A window that slides over the bar goes underneath it, or takes the bar off the screen instead —
  your choice, with a background-opacity slider if you want the window to show through.
- A window zoomed with a title-bar double-click stops at the bar instead of running under it
  (see [Maximized windows and the bar](#maximized-windows-and-the-bar)).
- **Move a window by dragging it** with a chord held — Option + Shift by default, the way Alt-drag
  works on Windows and Linux — from anywhere in the window, or from the title bar only. Off until you
  turn it on, on the **Modules** page, where the chord is whatever you make of Control, Option, Shift
  and Command: the useful one is the combination your own applications leave alone. Option-drag in
  window content is already a rectangular selection in Terminal and a duplicate in Figma, Illustrator
  and Photoshop, and Command-drag moves a file in Finder, which is why Shift comes with Option by
  default. At least one modifier is required. A plain drag is never touched. **The same chord on a
  double-click** gets the title-bar zoom anywhere on the window: it stops at the bar, and the second
  chord double-click puts the window back — the same remembered frame the title-bar double-click uses.
  A grabbed window is brought to the front, because the press the drag swallows is the click that would
  have raised it; **Bring the window to the front when I drag it** turns that off, for lining two
  windows up without the one in front getting in the way.
- **Resize a window by right-dragging it**, with the same chord held — the same module, the same
  switch, one more gesture. The window is four corners — the quadrant you press decides which — with a
  circle in the middle, about an eighth of the shorter side (never under 32 pt or over 120 pt), where
  the edge you drag toward follows your hand and the opposite edge mirrors it, so the window grows and
  shrinks around its own centre. Without the chord a right-button press is left entirely to the
  application — nothing read, nothing swallowed, no menu deferred. With it, a right-click that travels
  less than 3 pt is handed back as a click, so the menu still opens (on release rather than on press),
  and a window that cannot be resized keeps its right-drag. The writes are paced by what the window
  can take — a resize makes an application lay itself out again — and the newest position always
  lands, so a heavy window follows the hand instead of trailing it.
- **Switch windows from the keyboard** (off by default, **Modules** page): holding Option and tapping Tab
  opens a panel of the windows on this screen, on this desktop — the window in front first, then the
  order the bar shows. Tab again moves, Shift-Tab goes back, letting go of Option switches, Escape
  stays, and any other key commits and goes to the window. Option-Tab needs nothing from the system.
  **Command-Tab works too, and it is the only thing this app changes outside its own preferences**: no
  event tap can take ⌘⇥ (measured — the Dock's panel opens anyway), so choosing it switches macOS's own
  binding off, symbolic hotkey 1, while the module is on that chord — and puts it back when the chord
  or the module changes, when the bar quits, and when the uninstall script runs.
  **Five layouts** — a list, a row of cards, a strip of icons, a grid of them, or the windows
  themselves as pictures with their titles and the application's icon in the corner, the way
  Alt-Tab looks on Windows — picked on the
  **Modules** page, along with two more arrangements: the entries come **as they come** or **most
  recent first** (the application you were last in, then the one before that), and an entry is
  either **every window** or **one per application**, which is the system switcher's shape drawn in
  this panel. The layout is a drawing, not a behaviour: Tab moves the same way in all of them, and
  the panel is sized to the layout and to the display it opens on.
- **Bar modules**: the strip can carry modules of its own at its left end, before the window buttons,
  in an order the settings page decides (**Modules → In the bar**) — and a module added later joins
  the end of that list rather than needing a preference edited by hand. There are two today: the
  pager, and the launcher below.
- **A pager of the desktops**, at that left end (off by default, **Modules** page): one numbered cell
  per desktop — **1**, **2**, **3** — with the desktop in front filled in the accent colour, and a
  click to go to another. Clicking the one you are on does nothing; that is what the accent is for.
  Each cell is 22 × 34 pt at the bar's usual 32 pt. **The cells are pinned**: a desktop takes its
  place the first time the pager sees it and keeps it, so adding or removing one never moves an icon
  under the pointer, and the highlight follows a desktop change — a ⌃→ or Mission Control — at once
  rather than at the next tick. It reads the window server rather than Accessibility, which is what
  lets it know about the desktops you are not on, and it needs no permission of any kind — no
  Accessibility grant, no screen recording.
- **A launcher of windows** (off by default, **Modules** page): a shortcut per application that opens
  a window of it — a Finder window on a folder, a terminal in one, three of them if the entry asks for
  three — **on the desktop you are on**, with the application brought forward. **The chord is yours**:
  click it on the Launcher page and press ⌘E, ⌥⌘T, Control-Option-1, whatever; it is taken from every
  application while the module is on, so ⌘E stops being Use Selection for Find everywhere. The same
  shortcuts are a row of application icons at the bar's left end, for a click instead of a chord.
  A window is *a folder opened with an application*, which is how Terminal, iTerm, Zed and the editors
  answer every press with a new window on the desktop in front. **Finder is the exception** — it
  answers a folder it already has a window for by bringing that window forward, from another desktop
  by taking you there — so a Finder shortcut opens a window on an empty folder nobody shows and then
  points it at the folder you asked for: a new window here every press, at the price of one Automation
  grant for Finder, asked once. **A shortcut can carry a web address instead of a folder**: `google.com`
  is enough (the `https://` is added), and the address is handed to the application — a browser opens it
  the way it opens a link. **New window** asks for a window rather than a tab by passing
  `--new-window` with a request for a new instance, which is what the Chromium browsers understand:
  on Helium every press is a fresh window at the address, measured 5 → 6 → 7 windows.
- Steps aside while a window fills the screen — a film, a browser tab gone full screen — and
  comes back when you leave. **Stay visible over full-screen video** turns exactly that off, for the
  case where you want the bar more, not less: the bar stays drawn over the picture.
- No Dock icon, no menu bar. Right-click the empty part of the bar for settings and Quit.
- Starts at login once you install the agent (`./scripts/login-item.sh install`); quitting the bar
  keeps it quit until the next login.

## Requirements

- macOS 14 or newer.
- Command Line Tools (`xcode-select --install`). A full Xcode install is not needed — there is
  no project file, `build.sh` calls `swiftc` directly.
- **Accessibility permission**, for reading and controlling other applications' windows.

## Install

One command, from a clone to a bar at the bottom of the screen:

```bash
./scripts/install.sh
```

It builds when `myBar.app` is missing or older than the sources, installs the login item (which
starts it), takes the real Dock off the screen, and checks that the bar is running. `--keep-dock`
leaves the Dock where it is, `--no-launch` skips the extra open and the running check — the login
item it installs starts the bar at once — and `--force-build` rebuilds regardless.

## Build and run

```bash
./build.sh          # produces myBar.app in this directory
open ./myBar.app
```

Quit the running bar before `./build.sh`: macOS kills a running process whose bundle
changes under it (the crash log says `SIGKILL (Code Signature Invalid)`), and the screen is
left without a bar until the next start. With the login agent installed it comes back on its
own within a second or two; without it, `open ./myBar.app`.

On first launch the bar shows a permission row: click **Open Settings**, then switch myBar on
under Privacy & Security → Accessibility. Without the grant the bar has nothing to list.

### Start at login

```bash
./scripts/login-item.sh install   # also starts it now
./scripts/login-item.sh status
./scripts/login-item.sh remove
```

It writes `~/Library/LaunchAgents/dev.mybar.app.plist`, which runs the binary inside this folder at
login. launchd supervises it unconditionally — a crash, a kill or any other exit brings the bar back
within about five seconds — and **Quit** unloads the agent first, which is what makes quitting stick. The agent holds the absolute path, so **move or
rename this folder and run `install` again**. The build pins its deployment target (`-target arm64-apple-macos14.0`)
because a binary whose minimum macOS is newer than the system is silently unlaunchable — `open`
fails with error -10825, even though the executable still runs from a terminal.

## Uninstall

```bash
./scripts/uninstall.sh --dry-run              # print every step, change nothing
./scripts/uninstall.sh                        # stop it, remove the login item, restore the Dock
./scripts/uninstall.sh --stock-dock           # ... with macOS's own Dock defaults, not the snapshot
./scripts/uninstall.sh --all                  # ... and delete the app, the certificate and the keypair
```

What a bar leaves behind is not one file: a LaunchAgent starts it, the settings domain holds what it
looked like, a snapshot holds what the Dock looked like before it was hidden, a built app is what
runs, and a self-signed certificate is what the Accessibility grant survives rebuilds on. The script
handles all of them, and it never touches this folder — the source is the one thing an uninstaller
should not decide to delete.

By default the Dock goes back to **what it was before myBar first hid it**, from
`~/Library/Application Support/myBar/dock-backup.sh`. `--stock-dock` ignores that and deletes the keys
myBar set instead, so macOS applies its own defaults — which are not a constant: a clean macOS 26
guest put `tilesize` at 128, so writing 64 would have resized the Dock. With no snapshot the script leaves the
Dock alone and says so — the way back is `./scripts/show-dock.sh`, which then deletes the keys
myBar set rather than inventing values for them.

Export the settings first if you want them back: **Settings → About → Export…**, or
`defaults export dev.mybar.app ~/Desktop/myBar-settings.plist`. Import restores them after a reinstall.

One step is always manual, because no supported command line reaches it: **the Accessibility grant**.
Open System Settings → Privacy & Security → Accessibility, select myBar and press −. The row stays
in that list until it is removed there, even after the app is gone.

## Distribution

```bash
./scripts/make-dmg.sh            # → dist/myBar-0.1.dmg
./scripts/make-dmg.sh --open     # and mount it to look at
```

The image carries the signed app, an `Applications` shortcut, a `Read me.txt`, and the two commands a
copy of the app cannot run by itself: **Install at login.command** (writes the same LaunchAgent
`scripts/login-item.sh` does, for `/Applications/myBar.app`) and **Hide the Dock.command**.

**It is not ready to hand to anyone yet, and the test says why.** On a clean macOS 26.6.2 guest, with
the image quarantined the way a download is:

- `spctl -a -vv` → `rejected`, `origin=myBar Self-Signed`; the app does not launch, and `open` waits
  on a Gatekeeper dialog that has no answer headless.
- After clearing quarantine — which is what "Open Anyway" does — it launches normally (`open` exit 0),
  the login item starts it, and the Dock command hides the Dock.
- `Install at login.command` and `Hide the Dock.command` both worked unchanged.

So the mechanics are right and the signature is the problem: a self-signed certificate is only trusted
on the machine that made it. Distributing this needs a **Developer ID Application certificate and
notarisation** (Apple Developer Program, $99/year) — then `codesign --sign "Developer ID Application: …"
--options runtime`, `xcrun notarytool submit`, `xcrun stapler staple`, and no right-click is needed.
The `Read me.txt` in the image already tells a user to right-click → Open, so the current build is
usable by someone who knows that.

## The real Dock

The Dock draws in the same strip as the bar, so take it off the screen:

```bash
./scripts/hide-dock.sh
```

It turns on auto-hide with a reveal delay long enough that touching the bottom edge never brings the
Dock back, then restarts the Dock once. The settings it found are saved to
`~/Library/Application Support/myBar/dock-backup.sh` on the first run, and

```bash
./scripts/show-dock.sh
```

puts them back and restarts the Dock again. With no saved copy it deletes the keys the scripts set
instead of writing values of its own, so the macOS defaults apply untouched. myBar itself never reads
or writes `com.apple.dock` — only these scripts do, and only when you run them. Cmd+Tab, Mission Control, Spaces and the minimize target stay with Dock.app either
way.

macOS reserves screen space for the Dock and the menu bar and for nothing else, and no third-party app
can add to that. The bar does not need the reservation: it takes the title-bar double-click itself and
gives the window the frame a zoom would have if the screen ended at the bar. See
[Maximized windows and the bar](#maximized-windows-and-the-bar).

### If you want to keep the Dock

```bash
./scripts/small-dock.sh
```

shrinks the Dock to the bar's height, so macOS reserves exactly that strip and every zoom stops there
by itself. Measured on a 40 pt bar: the reservation becomes 40 pt (`visibleFrame` `0,40 1470x883`). The
bar is drawn opaque, so the Dock is invisible behind it — but it still tracks the pointer itself, which
is how pointing at the bottom edge reveals an auto-hidden Dock over any window. Hovering the bar
therefore shows the name labels of the icons hidden behind it, drawn as layers inside the Dock's own
window and impossible to turn off (there is no preference for them). Hiding the Dock is what makes
them go away.

## Settings

Click the gear at the right end of the bar, or right-click the bar and choose **Settings…**.
Changes apply as you make them. The window is a list of pages down the left — **Bar**, **Appearance**,
**Buttons**, **Access**, **Modules**, **Pins**, **Sleep**, **About** — and each page holds one screen of
settings, so the table below says which page each one is on. The modules' own pages (**Move**,
**Switcher**, **Volume**, **Pager**, **Launcher**) are folded under **Modules**, indented: the chevron
beside it opens and closes the list, and a module that is switched off is not in it at all, so the list
only ever holds pages that do something. **Modules** itself lists every module with its state and opens
its page, which is where a module is turned back on.

| Page | Setting | Default | Effect |
| --- | --- | --- | --- |
| Bar | Auto-hide | off | Slides the bar off the bottom edge, leaving one pixel as a hot edge to summon it. |
| Bar | Stay visible over full-screen video | off | A full-screen Space normally takes the bar off the screen until you leave it. On, the bar stays drawn over the picture; an ordinary window dragged over the strip still takes it away. |
| Bar | Double-click stops at the bar | on | Takes the title-bar double-click before the window zooms, and gives the window the frame a zoom would have if the screen ended at the bar. Only the double-click: the green button and edge-drag tiling still run to the screen edge, where the bar steps aside. Needs Accessibility, which the bar already needs. |
| Bar | When a window covers the bar | Stay on top | **Stay on top** draws the bar over whatever slides onto it — a window dragged down, a green-button zoom, an edge-tiled window. **Step aside** takes the bar off the screen instead and brings it back when the strip is clear. Either way something that fills the whole display still takes it away: a full-screen Space, or a browser's video fullscreen. |
| Bar | Show running apps with no windows | on | The tray left of the cup: one icon per running application that has nothing on the bar. Off, the bar is windows and pins only. |
| Bar | Include Finder | off | Finder always runs with no windows, so it is left out of the tray unless this is on. |
| Bar | Collapse the tray into a ▴ menu | off | One arrow instead of an icon per application. Clicking it lists the applications with no window; Pin and Quit sit one level down. |
| Bar | Show a bar on every display | off | One bar per screen. The double-click rule, "when covered" and the hover card are worked out per display. |
| Bar | Only the windows on that display | on | Each bar shows the windows of its own screen, by the middle of the window. Off, every bar shows every window. A window whose screen cannot be worked out keeps its button everywhere. |
| Bar | Only this desktop | off | macOS reports the windows of the desktop in front only, so an application working on another desktop has no button and appears in the tray instead. Off, that tray icon is the way to reach it in one click. On, the bar describes this desktop and nothing else and the application is left out until you switch to it. A minimized window here always keeps its button. |
| Bar | Quit an app when its last window closes | off | Ends the application instead of leaving it windowless in the tray. Only applications the bar watched lose a window are touched, and both Accessibility and the window server have to report nothing open. |
| Bar | Show the cup | on | Off, the bar ends at the gear and the Mac can sleep on its own. |
| Bar | Show the gear | on | Off, the gear is gone too. With both hidden the bar is buttons only — right-click it for Settings… and Quit. |
| Appearance | Height | 40 pt | Bar height. |
| Appearance | Colour | system | The bar's own colour. Empty means the system's window colour, which follows light and dark mode. |
| Appearance | Background opacity | 100 % | Below 100 % the windows behind the bar show through it. |
| Appearance | Corner radius | 5 pt | How round a task button's corners are. |
| Appearance | Spacing | 4 pt | The gap between buttons. |
| Appearance | Show a preview while hovering a button | off | A card above the bar with the window's picture and title. The picture needs Screen Recording; without it the title alone is shown. |
| Appearance | After | 0.6 s | How long the pointer rests before the card appears. |
| Appearance | Focused button | accent | The colour the focused window's button is drawn in. Empty means the system accent colour; a pinned application keeps its own colour. |
| Buttons | Keep window order fixed | on | Off, buttons follow window stacking, so the window you click jumps to the start. |
| Buttons | Group windows by application | on | On, the windows of one application share a place and are dragged as one. Off, each window has its own button and can be dragged anywhere — that arrangement lasts until the windows close. |
| Buttons | Click the focused window to minimize it | on | A click brings a window forward; clicking the one already in front minimizes it. A minimized window always comes back, never the other way round. |
| Buttons | Show window titles | on | Off, buttons are icon-only and shrink to the icon. |
| Buttons | Icon size | 16 pt | Window icons, 12–24 pt. Buttons widen with them; they never outgrow the bar. |
| Buttons | Maximum width | 190 pt | Upper bound for a button; longer titles truncate in the middle. |
| Access | Title size | 11 pt | How large window titles are drawn, 10–16 pt. |
| Access | Higher contrast | off | Stronger fills, a border around every button, minimized windows less faded. |
| Access | Larger cup and gear | off | Bigger targets at the right end of the bar. |
| Access | Minimum button width | 28 pt | Icon-only buttons are at least this wide, for a pointer that lands less precisely. Never narrower than the icon. |
| Access | Use the system's accessibility settings | on | Follows Reduce Motion (no slide when buttons change places), Reduce Transparency (the bar is opaque) and Increase Contrast. |
| Move | Move windows by dragging | off | Hold the chord and drag a window to move it. The window follows the pointer by the distance the pointer travels, its size never changes, and it is measured from the frame it had when the drag started, so an application that rounds the position it is given does not make it drift. A chord-held double-click gets the title-bar zoom anywhere on the window, and the second one puts it back. A drag without the chord still belongs to the application. Needs the Accessibility grant the bar already uses, and nothing else. A window in a full-screen Space, or one whose application refuses to be moved, stays where it is. |
| Move | Control / Option / Shift / Command | Option + Shift | Four switches — Control, Option, Shift, Command — and the chord is whichever of them are on. Any combination works; the last one on cannot be switched off, because a chord with no modifiers would take every drag in every application. Option alone is taken inside window content already: a rectangular selection in Terminal, a duplicate in Figma, Illustrator and Photoshop. Command is the most spoken for — Command-drag moves a file instead of copying it in Finder — which is why it is not the default. A chord saved by an earlier version as one of three names is migrated on first launch. |
| Move | Bring the window to the front when I drag it | on | The press a chord-drag swallows is the click that would have raised the window, so the raise is done by the rule instead — a window in the background sliding about behind the one in front is what this avoids. Off, the window is moved where it lies: the drag does not raise it and does not change what has the keyboard. |
| Move | Resize by right-dragging with the chord held | on | The third gesture of the same module, and the same chord. **Four corners**: the quadrant you press decides which one moves and the corner opposite stays exactly where it is, so the window has no side bands and no dead space. **A circle in the middle** — an eighth of the window's shorter side, kept between 32 pt and 120 pt — resizes the whole window around its own centre. Off, a chord-held right-drag is the application's again. A chord-held right-click that travels less than 3 pt is posted back to the application as a click, so a context menu still opens — on release rather than on press — and a window whose size is not settable keeps the gesture it always had. Each write is paced at twice the cost of the last one (2.1 ms on a Chromium window here, 3.5 ms on a TextEdit document) so a window that lays itself out slowly is never asked for more than it can take, and whatever the pacing skipped is written when the button comes up. |
| Move | Grab | Anywhere in the window | **Anywhere in the window** (Alt-drag as Windows and Linux have it), or **Title bar only** — the same top band the double-click rule recognises — to leave the content of every window alone. Title bar only also leaves the chord double-click to the title bar, where the double-click rule is on it anyway. |
| Switcher | Switch windows from the keyboard | off | Hold Option, tap Tab: a panel of the windows on this screen, on this desktop, in front-window-first bar order. Tab again to move, Shift-Tab to go back, release Option to switch, Escape to stay. Needs the same Accessibility grant as the bar, and nothing else. |
| Switcher | Trigger | Option + Tab | **Option + Tab** or **Command + Tab**. Option-Tab is claimed by nothing, so it needs no suppressing. Command-Tab is macOS's own and no event tap can take it, so choosing it switches the symbolic hotkey behind it (1) off while the module is on that chord — and puts it back when the chord or the module changes, when the bar quits, and when the uninstall script runs. It is the only thing this app changes outside its own preferences. |
| Pager | Show the desktops in the bar | off | A numbered cell per desktop at the left end of the bar, the current one filled with the accent colour; a click switches. The cells keep their places for good, and a click on the cell of the desktop you are already on does nothing. Reads the window server, so it knows about desktops you are not looking at — Accessibility only ever reports the one in front. Needs no permission at all. |
| Launcher | Open windows from a shortcut | off | A shortcut per application at the bar's left end and on a chord: a folder opened with an application, which is how a window of it is made. Nothing beyond the Accessibility grant the bar already asks for, plus **one Automation grant for Finder** the first time a Finder shortcut is pressed — Finder is the one application that refuses to open a folder twice. The buttons in the bar need no grant; the chords need Accessibility. |
| Launcher | Shortcuts | none | Each row is an application, a folder, how many windows to ask for, and its chord. **Click the chord and press the one you want** — Escape gives up, and a chord needs a modifier, because a bare letter belongs to every application. A new row starts on Control-Option and its number (⌃⌥1, ⌃⌥2 …) so it works before it is edited. The application menu lists the ones running now, with **Choose an application…** for everything else; the folder menu offers Home, Desktop, Documents and Downloads, with **Choose a folder…** for the rest. |
| Launcher | Address | none | A shortcut opens a folder or a web address, whichever the row was given: the folder menu has **Web address…**, and the row takes `google.com` — the `https://` is added when it opens, and a scheme of its own (`http://`, `mailto:`) is left alone. The address goes to the chosen application the way a link does. |
| Launcher | New window | off | Asks for a window rather than a tab: `--new-window` with a request for a new instance, which the Chromium browsers (Helium, Chrome, Brave, Edge) answer with one fresh window at the address. Measured on Helium: a plain open left the count at 4, this made it 5. Applications that do not take the flag keep the tab, which is why it is a switch. |
| Modules | In the bar | the desktops | The bar's own modules, in the order they are drawn at its left end, with an arrow each way to move one. Each row carries a **shown** / **hidden** button: hidden takes the module off the bar and nothing else — it keeps working (a hidden launcher still answers its chords, a hidden pager keeps its places), the order is untouched, and showing it again puts it back in the same place. Turning a module off is its own switch, one row up. A module added in a later version joins the end of this list on its own. |
| Switcher | Layout | List | **List** — icon, title and application per row, stacked — **Cards** — one card per window, left to right, icon above the title — **Icons** — large icons in one row, with the selected window named underneath — **Grid** — the same icons wrapped into rows of five — or **Previews** — each window's picture with its title underneath and the application's own icon in the picture's top-left corner, the shape Alt-Tab has on Windows, one ScreenCaptureKit frame per window at the size the tile draws, captured after the panel opens (the icon fills the whole tile, centred, until the picture arrives, and stands in for good if Screen Recording is off). A drawing, not a behaviour: the keys work the same in every one. The panel is sized to the layout and to the screen it opens on, and windows that do not fit are on the next page. |
| Switcher | Order | As they come | **As they come** — the window in front, then the rest in the order their applications are running — or **Most recent** — the application you were last in, then the one before that, each application's windows with the window in front first. macOS keeps no history of its own, so the order is recorded from the bar's launch: every activation, and every switch the panel makes. |
| Switcher | Entries | Every window | **Every window** — two windows of one application are two entries — or **One per application**, each with the number of windows it stands for. Choosing an application's entry raises that application exactly as its window's entry would. |
| Pins | Pinned colour | blue | The colour a pinned application is drawn in, picked with a colour wheel. The list under it shows what is pinned, with a Remove button. |
| Sleep | Keep the display awake too | on | While the cup is on, the screen stays on. Off, the Mac stays awake but the display still sleeps on its own timer. |

The About page shows the icon, the version, the settings file and the two reset buttons.
**Stop every interception** is on the About page, above **Restore the defaults**: one click turns off window
moving, the switcher and the double-click tap, and the bar keeps drawing. Nothing the bar leaves
behind lives outside its own preferences domain — the one thing it changes elsewhere is the system's
command-tab binding, which switching the switcher off puts straight back — so this and Quit come to
the same thing — Quit also takes the bar off the screen. Measured: after the button, a chord drag
moves nothing, a title-bar double-click gets the application's own zoom (923 pt, not cut at the bar)
and the switcher's chord opens nothing, with the bar still running.

**Restore the defaults** is on the About page. It asks first, then puts every setting on these pages
back the way it shipped. Pinned applications, the arrangement of the bar and the window frames the
double-click remembers are kept — they are content, not settings.

**Export…** and **Import…** sit above it. Export writes the whole settings domain — every switch, the
pins, the arrangement of the bar, the frames the double-click remembers — to one XML plist, which is
also what `defaults import dev.mybar.app <file>` reads, so it can be kept as a backup, edited by hand
or carried to another Mac. Import replaces the settings wholesale and applies them immediately, with
no relaunch.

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

263 cases over the rules that are decidable without a window server: the ordering rules (a focused
window must not move, a new window is appended, a closed one leaves the others in place), the occlusion
rule (what is drawn over the strip, and what counts as a fullscreen display), the cover mode (which of
the two takes the bar away, and that a full-screen Space takes it away unless the user asked to stay), the double-click rule (what counts as a title bar, what is left to the
application, and the frame a zoom should produce), the tray (which applications belong in it: one with
no window yes, one with a button no, a pinned one no, a background agent no, Finder only when asked),
the desktops (a window drawn here stays, one the window server puts elsewhere gives its button up, one
nothing can place — a minimized window — keeps it, and which applications count as working on another
desktop: a real window on one, not a popover, not a menu bar strip, not one pinned to every desktop),
the thumbnail matcher (same process and frame wins, another application in the same place does not,
a renamed window is found by frame, two windows sharing a title are refused, a palette is never
captured), quitting on the last window (an application the bar watched lose its last window yes, one Accessibility
still lists a window for no, one the window server still draws a window for no even when Accessibility
says otherwise, the bar never itself),
and the bar's order (which windows an entry collects, that pinning does not move an entry, where a
drag lands — including past the last button, in the gap between two, and on the two buttons of one
application — that an entry keeps its place while its application is quit, that grouping off really
is one place per window and one window per drag, that a minimum width can never clip the icon it
holds and that the system's transparency request makes the bar opaque, that a click minimizes only
the window already in front and always brings a minimized one back, and that the pin colour survives
the round trip through the defaults),
and moving a window by dragging (a chord of any four modifiers — and the empty one falling back to the
default — the device bits the flags carry, a chord answering for another one, the title in macOS's
order, the migration from the named chords, the reach — anywhere, title bar only, and a hit with no window behind it —
the bar never grabbing its own windows, the second click of a pair never starting a drag, the
chord-held double-click — only the second click of the
pair, only away from a title bar where the double-click rule has it anyway, and only while the
double-click rule is switched on — the switcher's list (the first press moves off the window in front,
forward and backward both wrap, one window stays selected, an empty desktop has none), its five
layouts (each tile size and the panel that comes out of it, the caps — twelve rows, ten tiles in a
strip, five columns of grid, rows the screen has no height for — a narrow screen giving the grid fewer
columns, and the page rule that keeps the selected window on the panel) and its two arrangements (the
window in front first, recency order with an application never used sorting last, a stable order inside
one application, and one entry per application with the count of what it stands for) — and the frame: measured from the grab so a drag to a second display
or a half point keeps its coordinates, and never a change of size).

## What it costs

```bash
./scripts/bench.sh           # three builds and three test runs, then the numbers
./scripts/bench.sh --quick   # one of each
```

Five numbers, measured on this machine, with budgets loose enough that only a real regression trips
them: the binary (1,061,536 B), the bundle (1,936 KB), a build (6.7–8.3 s), the suite (3.4–4.3 s),
and one bar render for forty windows (about 30 µs). The stripped build was 890,864 B at `fd06c25`;
the per-application mixer added 120,832 B and the window module's own pages with the right-drag
resizer 49,840 B, which is where the ceilings start now. It exits non-zero when one is well over, so
it can be run after a change without a second thought. Build and test time are the compiler's, not
the app's — what the bar costs while it runs is about 0.2 % of a core with the row drawn and a screen
full of windows, and nothing at all when nothing changes. The resizer adds no timer and no polling:
it is one bit in the mouse tap's mask, and the only work it does is per right-click. The pager is the
one module with a clock of its own: once a second it reads the window server's list and every window's
Space (**2.5–3.3 ms**, measured with `--pager-probe`), and it publishes only what changed — publishing
all of it every second cost 2.4 % of a core with spikes to 23 %, against **about 0.3 %** now. It draws
inside the bar's own view rather than in a panel of its own, so it costs nothing but the redraw of two
small cells when something actually changes.

Between renders the bar does one Accessibility pass every 0.7 s (a window list cannot be subscribed
to on macOS) and one window-server scan three times a second to know what is over its strip. Both are
the floor for what it does, and both have been the whole of its idle cost since 2026-12-11.

## Maximized windows and the bar

A window zoomed with a title-bar double-click lays itself out against the frame macOS reserves for the
Dock and the menu bar, and no third-party app can add to that frame. Rewriting the window afterwards
does not work either: a window that has already zoomed refuses the new size — measured on Chromium,
which accepted the write and stayed 923 pt tall through three seconds of polling — while a window that
never zoomed takes it.

So myBar takes the double-click before the application sees it. The event tap looks for a double-click
in the top 40 pt of a window — and, with the module's chord held, anywhere on it; if it is not on a control, a tab, a link or a text area, the click is
swallowed and the window gets the frame a zoom would have if the screen ended at the bar. That band is
chrome even for a window that draws its own title bar as web content — a frameless app reports nothing
else there — while a page keeps its double-clicks below the band. Windows that are already lower than
the bar's frame are pulled up to it. Measured on macOS 26:
a Finder window at `275,155 920x436` went to `0,33 1470x883` — bottom edge exactly on the bar's top
edge — and the second double-click put it back at `275,155 920x436`.

The frame to put back is remembered on disk, so the second double-click still restores after myBar
restarts or you log in again. An application with a size grid — a terminal, say — may not take the
frame exactly; a few points of overshoot still counts as "maximized", so the next double-click
restores instead of being handed back to the application.

Two deliberate limits. Only the double-click is taken: the green button and edge-drag tiling still run
to the screen edge. A window that has really zoomed refuses to be resized, so the tap writes the frame
first and only swallows the click when the window actually moved; otherwise the application gets it,
which is how its own zoom is undone. A window that already sits
in the bar's frame with no earlier frame to put back is likewise left exactly where it is, rather than
being handed to the application, which would zoom it over the bar. Those windows cover the
strip until they are toggled back. With **When a window covers the bar** left on *Stay on top* the bar
stays drawn over such a window; on *Step aside* it leaves the screen. A full-screen Space and a
browser's video fullscreen take the bar away in both modes, since they fill the display.

Turn the tap off with **Double-click stops at the bar**; myBar then zooms like macOS does and stands
aside. Either way the app keeps no code path that touches `com.apple.dock`.

## Known limits

- Other applications' menu bar items cannot be read or re-hosted, so the top-right corner of the menu
  bar is not reproduced. The bar's own tray at the right end is a different thing: it lists running
  applications that have no window, not menu bar items.
- The window manager cannot be hooked, so there are no window rules, tiling or snapping: the
  mover takes a dragged window where you put it and knows nothing else about it. Windows that
  refuse an Accessibility write cannot be moved this way at all.
- The hover picture needs Screen Recording. Without it the card shows only the title — that is the
  whole degradation, not a failure state.
- An arrangement made with grouping off lasts for the session: a window's place is keyed on the
  window, and a window that closes and reopens gets a new place at the end.
- A window whose application reports no title is only listed while it is the frontmost window —
  System Settings' own window is one. The rule is there to keep the desktop and palettes off the bar.

## Source map

| File | Purpose |
| --- | --- |
| `src/main.swift` | Entry point, `--dump` mode, panel lifetime, show/hide, settings reactions |
| `src/Quit.swift` | Unloading the login agent before the process stops, so Quit sticks |
| `src/Panel.swift` | The non-activating `NSPanel`, its tracking area, geometry |
| `src/AX.swift` | Accessibility window enumeration and the focus/minimize/close actions |
| `src/BarModel.swift` | Polling and workspace notifications, diffing the window list |
| `src/BarView.swift` | SwiftUI bar, task buttons, gear button, context menu |
| `src/Ordering.swift` | Fixed task-button order |
| `src/BarOrder.swift` | The bar's order: which windows make one entry, where a drag lands, what it does |
| `src/DragControl.swift` | The drag itself: mouse events, the lifted button, the frames it works in |
| `src/Pins.swift` | Pin rules: pinning and unpinning, the pin colour |
| `src/Settings.swift` | Persisted preferences |
| `src/SettingsFile.swift` | Exporting the whole domain to a plist, and reading one back |
| `src/Thumbnails.swift` | The hover card: the panel, the ScreenCaptureKit frame |
| `src/ThumbnailPick.swift` | Which on-screen window belongs to an Accessibility window, when the exact answer is not available: the frame-and-title guess, kept as the fallback |
| `src/SettingsView.swift` | The settings form |
| `src/SettingsWindow.swift` | The settings window |
| `scripts/install.sh` | One command: build, login item, Dock, start |
| `scripts/make-dmg.sh` | The disk image: app, Applications shortcut, and the two commands |
| `scripts/uninstall.sh` | The way back: stop, remove, restore, delete |
| `scripts/make-icon.sh` | Draws the app icon and packs `Resources/myBar.icns` — every size from one file of geometry |
| `Resources/myBar.icns` | The icon the bundle carries: a strip at the bottom edge with three equal window tiles, the focused one in the accent blue |
| `src/Tray.swift` | Which running applications have no window, and belong in the tray |
| `src/Spaces.swift` | Which desktop a window is on, and what the bar does about it |
| `src/Bars.swift` | Which screen a window is on, and what a bar per display shows |
| `src/LastWindow.swift` | Which of them to quit when the last window closes |
| `src/Occlusion.swift` | What covers the strip, the cover modes, what counts as fullscreen, and the pids the window server is drawing |
| `src/Zoom.swift` | The double-click rule: what counts as a title bar, the frame a zoom should produce, the AX flip |
| `src/MouseTap.swift` | The session event tap for the mouse: whose window the press is over, then the mover, the resizer, then the double-click rule |
| `src/KeyTap.swift` | The session event tap for keys: the switcher's keys, ahead of the application and in front of the session's own panels |
| `src/SystemHotKey.swift` | The system's command-tab binding, off while the switcher owns that chord |
| `src/Switcher.swift` | Command-Tab: which windows are on this screen, which is selected, and the panel that shows them |
| `src/SwitchStyle.swift` | The five layouts as arithmetic: how big a tile is, how many fit, and what the panel comes out as |
| `src/SwitchOrder.swift` | Which order the entries come in, and what one entry stands for — the two arrangements, as pure functions |
| `src/RecentApps.swift` | The record of which application was in front, most recent first: macOS keeps none |
| `src/WindowShot.swift` | One ScreenCaptureKit frame of a window, at the size the caller is going to draw it — shared by the hover card and the previews |
| `src/ZoomTap.swift` | The double-click rule, and the frames it remembers to put back |
| `src/WindowMove.swift` | Alt-drag: the chord rule, the reach rule, the frame a drag produces, and the chord-held double-click |
| `src/Resize.swift` | Right-drag resizing as arithmetic: which edges a press grabs, and the frame the drag produces |
| `src/ResizeTap.swift` | The right-button rule: the press it swallows, and the click it hands back |
| `src/Pager.swift` | The pager's arithmetic: the row of cells that fits in the bar, the little window rectangles, and which cell a point is over |
| `src/Launcher.swift` | The launcher: an entry as an application, a folder and a count, the store's rules, the ⌃⌥-digit chords, and the LaunchServices call that opens the windows |
| `src/LauncherStrip.swift` | The launcher's row of application icons in the bar |
| `src/PagerStrip.swift` | The pager itself: the window-server snapshot and the row of desktops in the bar |
| `src/BarModules.swift` | The modules that live in the bar rather than on a page, and the order they are drawn in |
| `src/Features.swift` | The optional modules, and the one place a licence would be asked |
| `src/Caffeine.swift` | The cup's power assertions |
| `src/SystemAccess.swift` | The system's Reduce Motion, Reduce Transparency and Increase Contrast switches |
| `src/Access.swift` | Contrast, opacity, and the ranges titles and icon-only buttons may take |
