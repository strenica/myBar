import AppKit
import Combine
import SwiftUI

// The uninstall script runs this before it deletes the app: the one piece of system state the bar can
// change, put back without the app having to be running.
if CommandLine.arguments.contains("--enable-app-switcher") {
    SystemHotKey.setEnabled(SystemHotKey.appSwitcher, true)
    print("⌘⇥ is the system's again")
    exit(0)
}

if CommandLine.arguments.contains("--dump") {
    // The settings that decide what the bar does with those windows, so a dump answers "why is this
    // not happening" without attaching a debugger.
    let settings = Settings.shared
    var report = TaskWindow.dump() + """

    settings: showThumbnails=\(settings.showThumbnails) thumbnailDelay=\(settings.thumbnailDelay) \
    autoHide=\(settings.autoHide) barHeight=\(settings.barHeight) showTray=\(settings.showTray) \
    trayCollapsed=\(settings.trayCollapsed) currentSpaceOnly=\(settings.currentSpaceOnly) \
    windowMove=\(settings.windowMove) windowMoveChord=\(settings.windowMoveChord.title) \
    windowMoveReach=\(settings.windowMoveReach.rawValue) windowMoveFocus=\(settings.windowMoveFocus) \
    windowResize=\(settings.windowResize)
    """
    // Which desktop the window server puts each window on, so "why is that window not on the bar" is
    // answerable from a dump rather than from a debugger.
    if settings.currentSpaceOnly { report += Spaces.report(TaskWindow.list()) }
    // Whether per-application volume can work here at all: 0 means a tap was made and taken away,
    // anything else is the reason it will not.
    // The pager's own account: how many desktops it can see, and how many windows it can place on them.
    // A pager that draws one empty cell is usually a display whose Spaces the window server would not
    // name, and this says so without a debugger.
    let pagerDesktops = Spaces.desktops(of: CGMainDisplayID())
    let pagerWindows = PagerList.windows(excluding: ProcessInfo.processInfo.processIdentifier)
    report += "pager=\(settings.pager) bar=\(settings.barModules.joined(separator: ",")) "
    report += "pinned=\(settings.desktopOrder.map(String.init).joined(separator: ",")) "
    let paged = Pager.byDesktop(pagerWindows, desktops: pagerDesktops)
    let perDesktop = pagerDesktops.map { "\($0):\(paged[$0]?.count ?? 0)" }.joined(separator: " ")
    report += "desktops=\(pagerDesktops.count) active=\(Spaces.active() ?? 0) "
    report += "windows=\(pagerWindows.count) [\(perDesktop)]\n"
    report += "appVolume=\(settings.appVolume) levels=\(settings.appVolumeLevels.count) "
    report += "tap=\(AppVolumeMixer.tapAvailability())\n"
    print(report)
    // Accessibility trust belongs to the app that owns it, so `open --args --dump` plus
    // MYBAR_DUMP is the only way to dump the list the way the running bar sees it.
    if let path = ProcessInfo.processInfo.environment["MYBAR_DUMP"] {
        try? report.write(toFile: path, atomically: true, encoding: .utf8)
    }
    exit(0)
}

// `--pager-probe`: what one refresh of the pager costs, phase by phase. The pager redraws once a
// second, so the only figure that matters is how small one of these is.
if CommandLine.arguments.contains("--pager-probe") {
    let own = ProcessInfo.processInfo.processIdentifier
    let display = CGMainDisplayID()
    func clock() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }
    func milliseconds(_ work: () -> Void) -> Double {
        // Warm, then measured: the first call in a process pays for the window server connection.
        for _ in 0..<3 { work() }
        let rounds = 30
        let began = clock()
        for _ in 0..<rounds { work() }
        return (clock() - began) / Double(rounds) * 1000
    }
    let list = milliseconds { _ = PagerList.windowServerWindows() }
    let withSpaces = milliseconds { _ = PagerList.windows(excluding: own) }
    let desktops = milliseconds { _ = Spaces.desktops(of: display) }
    let current = milliseconds { _ = Spaces.currentSpace(of: display) }
    let all = PagerList.windows(excluding: own)
    print(String(format: "window list %.2f ms, with the Spaces query %.2f ms (%d windows), "
                 + "desktops %.2f ms, current Space %.2f ms",
                 list, withSpaces, all.count, desktops, current))
    exit(0)
}

// `--volume-probe`: build the per-application graph for the levels in the settings, say what
// happened, and take it away. The one way to see why the mixer will not run, since a refused build
// changes nothing anyone can hear or see.
if CommandLine.arguments.contains("--volume-probe") {
    let mixer = AppVolumeMixer.shared
    let apps = AppVolumeMixer.apps()
    let held = Settings.shared.appVolumeLevels
    let built = mixer.apply(levels: held, apps: apps)
    print("apps=\(apps.count) levels=\(held.count) built=\(built) running=\(mixer.isRunning) " +
          "taps=\(mixer.tapCount) failure=\(mixer.failure) teardown=\(mixer.teardown)")
    mixer.stop()
    exit(0)
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()

/// One display's bar: its panel, the drag that lives in it, and whether it is showing.
///
/// One of these per screen when the user asked for a bar on every display; one in total otherwise.
/// The pieces that belong to a screen live here, the pieces that belong to the application (the
/// window list, the ordering, the double-click tap) stay on the delegate and are shared.
private final class Strip {
    let screen: NSScreen
    let panel: TaskPanel
    let drag: DragControl
    /// The desktops this bar draws, when the module is on. One per strip, so a bar on a second display
    /// describes that display's desktops rather than the first one's.
    let pager = PagerWatcher()
    /// Whether the bar is meant to be visible here — auto-hide and a window over the strip are the
    /// two things that take it away, and they are remembered separately.
    var isShown = true
    /// Off the screen entirely because a window is drawn over the strip this bar occupies.
    var isSteppedAside = false
    var pendingHide: DispatchWorkItem?
    /// Which cover transition this strip is in, so a fade that has been overtaken cannot order it
    /// out afterwards.
    var generation = 0

    init(screen: NSScreen, panel: TaskPanel) {
        self.screen = screen
        self.panel = panel
        self.drag = DragControl()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = BarModel()
    /// The one session tap, with both mouse rules behind it: the title-bar double-click and the window
    /// mover. See `MouseTap` for why there is only one.
    private let mouse = MouseTap()
    /// The Command-Tab switcher, a module of its own: it reads no mouse event. The keys it needs come
    /// from `keys`, which sits at the HID level because that is the only place ahead of the system's
    /// hotkeys — the mouse rules stay at the session level, where the mouse actually works.
    private let keys = KeyTap()
    private let switcher = Switcher()
    /// The launcher's chords, on the same tap as the switcher: Control-Option and a digit opens a
    /// window, in whichever application is in front.
    private let launcher = LauncherKeys()
    /// Per-application volume: one graph for every application that is not at full volume.
    private let volume = AppVolumeMixer.shared
    private var volumeWatch: Timer?
    /// The applications the mixer was last told about. Kept, because reading it costs 10.8 ms —
    /// measured — and a slider sends an event per pixel: enumerating on each one saturated the main
    /// thread and made the sound and the thumb arrive seconds late.
    private var knownApps: [AudioApp] = []
    /// The menu-bar speaker: a module of its own, so it exists only while it is asked for.
    private let volumeItem = VolumeItem()
    private var strips: [Strip] = []
    /// The display the bar lives on, by display id, resolved once at launch.
    ///
    /// The "main" screen is the display of the key window, and while an application sits in a
    /// fullscreen Space that is the Space's own screen — a phantom with a shifted frame. Following
    /// it put the bar at `x = -1309` after a fullscreen Space closed, with only a fragment of it on
    /// screen and the Dock showing through. A display id does not have that problem.
    private var barDisplayID: NSNumber?
    private var occlusionTimer: Timer?
    private var cancellables = Set<AnyCancellable>()
    /// Held so the signal source lives as long as the app.
    private var termination: DispatchSourceSignal?
    private let settings = Settings.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildStrips()
        if !AX.trusted { AX.requestTrust() }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        showAll()
        // What the switcher lists first when it is asked for the most recent: macOS has no history of its
        // own, so it is recorded from here on.
        RecentApps.shared.start()
        restoreOnTermination()
        startOcclusionWatch()
        updateZoomTarget()
        // The key tap delivers; what a key means is these two modules' decision, in that order: the
        // switcher's chord is the system's own and must see every key it owns, and the launcher only
        // takes a key it has a shortcut for.
        keys.handler = { [weak self] type, event in
            guard let self else { return Unmanaged.passUnretained(event) }
            if self.switcher.handle(type: type, event: event) == nil { return nil }
            return self.launcher.handle(type: type, event: event)
                ?? Unmanaged.passUnretained(event)
        }
        updateRules()
        // The module can be on at launch; nothing is applied until it has been asked once.
        updateVolume()
        // The subscription below skips its first value, so the launch-time hide has to be
        // requested here or an auto-hiding bar would stay visible until the pointer left it.
        if settings.autoHide { for strip in strips { scheduleHide(strip, after: 2.5) } }

        // Turning auto-hide off must bring a hidden bar back immediately, rather than leaving
        // the panel parked off-screen until the pointer finds the hot edge.
        settings.$autoHide
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                // Same `willSet` catch as the height: `scheduleHide` reads the setting, which has
                // not changed yet at this point, so it would refuse to schedule the hide.
                DispatchQueue.main.async {
                    if enabled {
                        for strip in self.strips { self.scheduleHide(strip, after: 2.5) }
                    } else {
                        self.showAll()
                    }
                }
            }
            .store(in: &cancellables)

        settings.$cover
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                // Reads the mode it was told about, which `willSet` has not applied yet.
                DispatchQueue.main.async { self?.updateOcclusion() }
            }
            .store(in: &cancellables)

        // One tap serves both rules, so either switch is a reason to reconsider whether the tap should
        // exist at all — and which of the two rules it should run.
        settings.$doubleClickZoom
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateZoomTarget()
                    self?.updateRules()
                }
            }
            .store(in: &cancellables)

        // Per-application volume: the switch builds the graph, and every level change goes straight
        // through to it. A timer watches the applications themselves, because one of them starting
        // to play is what adds a tap.
        settings.$appVolume
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateVolume() } }
            .store(in: &cancellables)

        settings.$appVolumeLevels
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateVolume() } }
            .store(in: &cancellables)

        settings.$showVolumeItem
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateVolumeItem() } }
            .store(in: &cancellables)

        settings.$windowMove
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        settings.$switcher
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        settings.$launcher
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        // The list is read off the tap thread on every press, so an edit is pushed like a change of
        // chord: the next ⌃⌥1 opens what the page says it opens.
        settings.$launchers
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        // The layout and the two arrangement settings are read when the panel is built, so a change is
        // pushed to the switcher the same way a change of chord is — no relaunch, and the next press
        // uses it.
        settings.$switcherStyle
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        settings.$switcherOrder
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        settings.$switcherEntries
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        // The chord and the reach are read off the tap thread for every mouse event, so a change to
        // either is pushed to it. `@Published` fires before the value is stored, hence the hop.
        settings.$windowMoveModifiers
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        settings.$windowMoveReach
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        // Bringing the window to the front is read off the tap thread at the grab, like the chord.
        settings.$windowMoveFocus
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        settings.$windowResize
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        // The pager: a switch starts or stops the watcher in every strip, and the order the bar draws
        // its modules in is the same kind of change — the strip is rebuilt either way.
        for change in [settings.$pager.map { _ in true }.eraseToAnyPublisher(),
                       settings.$barModules.map { _ in true }.eraseToAnyPublisher(),
                       settings.$hiddenModules.map { _ in true }.eraseToAnyPublisher()] {
            change
                .dropFirst()
                .removeDuplicates()
                .sink { [weak self] _ in DispatchQueue.main.async { self?.updatePager() } }
                .store(in: &cancellables)
        }

        // `doubleClickZoom` decides whether the chord double-clicks at all, so the mover hears about it
        // as well as the tap that does the title-bar half.
        settings.$doubleClickZoom
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateRules() } }
            .store(in: &cancellables)

        // One bar per display, or one in total: panels are made and thrown away, so nothing about
        // this is a redraw.
        settings.$allDisplays
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.buildStrips()
                    self.showAll()
                    self.updateZoomTarget()
                    self.updateOcclusion()
                }
            }
            .store(in: &cancellables)

        // The bar's height is geometry, not a redraw: the panel frame and the frame a double-click
        // produces are both computed from it, and neither follows from SwiftUI re-rendering. Without
        // this the bar kept its old size and a double-click still filled to the old strip.
        settings.$barHeight
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                // `@Published` fires in `willSet`, so the property still holds the old height while
                // this runs and `Geometry` would compute the old frame. One turn later it is set.
                DispatchQueue.main.async { self?.relayout() }
            }
            .store(in: &cancellables)

        // Ordering lives in the model, so flipping it needs a refresh rather than a redraw.
        settings.$keepOrder
            .dropFirst()
            .sink { [weak self] _ in self?.model.refresh() }
            .store(in: &cancellables)
    }

    // MARK: the bars

    /// The display the bar belongs to, by id, never whatever the system calls main this instant.
    private func primaryScreen() -> NSScreen? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        if let barDisplayID,
           let match = NSScreen.screens.first(where: { $0.deviceDescription[key] as? NSNumber == barDisplayID }) {
            return match
        }
        // The primary display always has its origin at zero; a Space's phantom screen does not.
        let screen = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first
        barDisplayID = screen?.deviceDescription[key] as? NSNumber
        return screen
    }

    /// The displays that get a bar: one, or every screen when the user asked for that.
    ///
    /// Left to right, so the same screens always come back in the same order and a rebuild does not
    /// shuffle the strips.
    private func barScreens() -> [NSScreen] {
        if settings.allDisplays {
            return NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
        }
        return primaryScreen().map { [$0] } ?? []
    }

    private func displayIDs(_ screens: [NSScreen]) -> [NSNumber] {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return screens.compactMap { $0.deviceDescription[key] as? NSNumber }
    }

    /// Throw the panels away and make one per display that should have one.
    private func buildStrips() {
        // The card belongs to a button of a panel that is about to stop existing.
        Thumbnails.shared.cancel()
        for strip in strips {
            strip.pendingHide?.cancel()
            strip.drag.cancel()
            strip.panel.orderOut(nil)
            strip.panel.close()
        }
        strips.removeAll()

        let screens = barScreens()
        for screen in screens {
            let panel = TaskPanel(contentRect: Geometry.shownFrame(on: screen))
            let container = BarContainerView()
            let strip = Strip(screen: screen, panel: panel)

            let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                as? NSNumber)?.uint32Value
            let hosting = NSHostingView(rootView: BarView(model: model, pager: strip.pager,
                                                          drag: strip.drag,
                                                          displayID: displayID))
            hosting.frame = container.bounds
            hosting.autoresizingMask = [.width, .height]
            container.addSubview(hosting)
            updatePager()
            container.onEnter = { [weak self, weak strip] in
                guard let self, let strip else { return }
                self.show(strip)
            }
            container.onExit = { [weak self, weak strip] in
                guard let self, let strip else { return }
                self.scheduleHide(strip, after: 0.25)
            }

            panel.contentView = container
            strip.drag.start(panel: panel, hosting: hosting, model: model)
            panel.setFrame(Geometry.hiddenFrame(on: screen), display: false)
            panel.orderFrontRegardless()
            strips.append(strip)
        }

        // The hover card is placed against the bar the pointer is on, never against a screen: on a
        // full-screen Space the screen list has no zero-origin entry and the card ends up off the
        // bottom.
        Thumbnails.shared.barFrame = { [weak self] in
            guard let self, !self.strips.isEmpty else { return nil }
            let pointer = NSEvent.mouseLocation
            return (self.strips.first { $0.panel.frame.contains(pointer) } ?? self.strips[0]).panel.frame
        }
    }

    /// Rebuild only when the set of displays changed: a screen plugged in, a resolution that made a
    /// display disappear for a moment, a setting flipped.
    private func rebuildIfNeeded() {
        guard displayIDs(barScreens()) != displayIDs(strips.map(\.screen)) else { return }
        buildStrips()
        showAll()
    }

    /// Whether anything is on screen: nobody can be looking at a hidden bar, so polling is waste.
    private func updatePaused() {
        model.isPaused = !strips.contains { $0.isShown && !$0.isSteppedAside }
    }

    private func show(_ strip: Strip, refreshing: Bool = true) {
        strip.pendingHide?.cancel()
        strip.isShown = true
        // A window owns the strip; `updateOcclusion` brings the bar back once it is clear.
        guard !strip.isSteppedAside else { return updatePaused() }
        strip.panel.setFrame(Geometry.shownFrame(on: strip.screen), display: true)
        // A fade that was cut short would otherwise leave the bar semi-transparent for good.
        strip.panel.alphaValue = 1
        strip.panel.orderFrontRegardless()
        updatePaused()
        // Kept as it was: a pointer arriving on the bar reads the list now, so a window closed in the
        // last fraction of a poll is already gone from the row when the pointer gets there.
        if refreshing { model.refresh() }
    }

    /// The row is the application's, not a panel's, so a rebuild pays for one window list however many
    /// displays there are: reading it once per strip ran the whole Accessibility pass twice on two
    /// screens, on the main thread, while the new panels waited to be drawn.
    private func showAll() {
        for strip in strips { show(strip, refreshing: false) }
        model.refresh()
    }

    private func hide(_ strip: Strip) {
        guard settings.autoHide, !strip.isSteppedAside else { return }
        // A drag cannot survive the bar leaving: the figure would hang in the air over whatever is
        // there and the buttons would stay dimmed. The card belongs to a button that has just gone.
        strip.drag.cancel()
        Thumbnails.shared.cancel()
        strip.isShown = false
        strip.panel.setFrame(Geometry.hiddenFrame(on: strip.screen), display: false)
        updatePaused()
    }

    /// Grace period before hiding, so sliding the pointer from the hot edge up into the bar
    /// does not flicker it away.
    private func scheduleHide(_ strip: Strip, after delay: TimeInterval) {
        guard settings.autoHide else { return }
        strip.pendingHide?.cancel()
        let work = DispatchWorkItem { [weak self, weak strip] in
            guard let self, let strip, !strip.isSteppedAside else { return }
            if !strip.panel.frame.contains(NSEvent.mouseLocation) { self.hide(strip) }
        }
        strip.pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Nothing to put back in the Dock: myBar does not touch it. The remembered frames are written
        // on their own queue, so give them the chance to land — and the system's ⌘⇥ goes back if the
        // switcher had taken it, which is the one thing this app ever changes outside its own
        // preferences.
        ZoomTap.flushSaved()
        SystemHotKey.setEnabled(SystemHotKey.appSwitcher, true)
        // Every tapped application is heard through this graph and nowhere else.
        volume.stop()
    }

    // MARK: per-application volume

    /// Build the mixer's graph while the module is on, and take it away the moment it is not.
    ///
    /// The graph is what mutes a tapped application: it plays back through `volume` or not at all, so
    /// the one thing that must never happen is leaving it up after the module is switched off.
    private func updateVolume() {
        updateVolumeItem()
        guard Feature.appVolume.isUnlocked, settings.appVolume else {
            volumeWatch?.invalidate()
            volumeWatch = nil
            volume.stop()
            return
        }
        // Only the gains change here: the list is the timer's job, and nothing is enumerated on a
        // drag event.
        if knownApps.isEmpty { knownApps = AppVolumeMixer.apps() }
        _ = volume.apply(levels: settings.appVolumeLevels, apps: knownApps)
        guard volumeWatch == nil else { return }
        // An application that starts playing is a tap that has to be added, and one that quits is a
        // tap that has to go. Two seconds is a mixer's worth of latency, not a UI's.
        let ticker = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let apps = AppVolumeMixer.apps()
            if apps != self.knownApps { self.knownApps = apps }
            _ = self.volume.apply(levels: self.settings.appVolumeLevels, apps: self.knownApps)
        }
        ticker.tolerance = 0.5
        RunLoop.main.add(ticker, forMode: .common)
        volumeWatch = ticker
    }

    /// The menu-bar speaker exists while the module is on and its own switch is on. Both, because a
    /// speaker that opens levels for a module that is off would do nothing when moved.
    private func updateVolumeItem() {
        if Feature.appVolume.isUnlocked, settings.appVolume, settings.showVolumeItem {
            volumeItem.show()
        } else {
            volumeItem.hide()
        }
    }

    // MARK: occlusion

    /// Watches for a window reaching into the bar's strip. Native fullscreen changes Space and
    /// posts a notification, but a browser's video fullscreen is only a window resize, and a
    /// window dragged over the edge posts nothing at all, so the window server has to be asked.
    /// That round trip measures 1.4-2.3 ms, and every tick pays it: at 1 s the cost sat inside the
    /// noise of the existing poll, at 0.4 s it measured 0.6% of a core. 0.3 s is what makes the
    /// bar leave the moment a film fills the screen; measured here, a minute of running at 0.3 s
    /// cost the same 1.5% of a core as 0.5 s did, so the extra scans are cheaper than the poll
    /// they ride on.
    private func startOcclusionWatch() {
        let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in self?.updateOcclusion() }
        // Slack, so this scan can share a wake-up with whatever else the system is running. The
        // interval the user sees stays 0.3 s.
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        occlusionTimer = timer

        // Latency only: a native fullscreen Space and an app switch both change what covers the
        // strip, and waiting up to a third of a second for that looks like the bar lagging.
        let center = NSWorkspace.shared.notificationCenter
        // Waking from sleep counts too: the display can come back with the panel having lost its
        // membership of the Space or its place on screen, and the bar then exists without being
        // visible — which reads as "the bar is gone" even though the process is fine.
        // The strips exist now, so the pager can be started in them; a rebuild of the strips (a display
        // plugged in or out) calls this again from `buildStrips`.
        for name in [NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didWakeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.updateOcclusion()
                // A desktop switched by ⌃→ or by Mission Control moves the pager's highlight with it:
                // a highlight that waits for the next tick is a highlight that lies about which icon
                // is the desktop in front.
                self.updatePager()
                if name != NSWorkspace.didActivateApplicationNotification { self.rejoinSpaces() }
            }
        }
        // Launching while something already covers the strip must not flash the bar on top of it.
        updateOcclusion()
        updatePager()
    }

    private func updateOcclusion() {
        // A mode that can never step aside does not need the window server at all. Every path in
        // `takesBarAway` returns false for stay-on-top plus staying over full-screen video, and this
        // scan runs 3.3 times a second.
        let displays = strips.map(\.screen.frame)
        let look = settings.cover == .stayOnTop && settings.stayOverFullScreen
            ? Occlusion.Look.blind(displays: displays.count)
            : Occlusion.look(displays: displays)
        for (strip, fullscreen) in zip(strips, look.fullscreen) {
            updateOcclusion(strip, windows: look.windows, fullscreen: fullscreen)
        }
    }

    /// Each display decides for itself: a film filling the second screen does not take the bar off
    /// the first one, where nothing covers anything.
    private func updateOcclusion(_ strip: Strip, windows: [CGRect], fullscreen: Bool) {
        let screen = strip.screen
        let covered = Occlusion.takesBarAway(Geometry.shownFrame(on: screen),
                                             windows: windows,
                                             fullscreen: fullscreen,
                                             mode: settings.cover,
                                             stepsAsideForFullScreen: !settings.stayOverFullScreen)

        guard covered != strip.isSteppedAside else { return }
        strip.isSteppedAside = covered
        strip.generation &+= 1
        let generation = strip.generation

        if covered {
            // Out of the way entirely, hot edge included: an auto-hidden bar left in place
            // would put its one-point sliver on the bottom of the picture.
            strip.pendingHide?.cancel()
            strip.drag.cancel()
            // The card would otherwise float over the window that just covered the bar: it is at a
            // level of its own and joins every Space.
            Thumbnails.shared.cancel()
            updatePaused()
            // Straight out, no hold: the bar must not sit on a picture for a moment longer
            // than the poll that noticed it. The fade is short enough to read as a
            // transition and long enough that the order-out is not a blink.
            fade(strip.panel, to: 0) { [weak strip] in
                guard let strip else { return }
                guard strip.generation == generation else {
                    // Overtaken by a newer transition, which owns the alpha — unless the bar came
                    // back, where the fade we started can still have carried it towards zero behind
                    // the new frame and left it up but invisible.
                    if !strip.isSteppedAside { strip.panel.alphaValue = 1 }
                    return
                }
                strip.panel.orderOut(nil)
                strip.panel.alphaValue = 1
            }
        } else if strip.isShown {
            // Snapped back in rather than faded: a window fading up from zero shows its own
            // backing for a frame, and next to a film that frame is a dark band.
            strip.panel.alphaValue = 1
            show(strip)
        } else {
            // Still auto-hidden: put the hot edge back where the pointer can find it.
            strip.panel.alphaValue = 1
            strip.panel.setFrame(Geometry.hiddenFrame(on: screen), display: false)
            strip.panel.orderFrontRegardless()
            updatePaused()
        }
    }

    /// Put the window back on every Space.
    ///
    /// `canJoinAllSpaces` is not durable: add a Space to the display and the window comes back as a
    /// member of the one it was created on — `CGSCopySpacesForWindows` reported `[1]` while the
    /// display had `[1, 4, 48]` — so the bar is missing from every desktop but the first, with no
    /// window of ours on them at all. Setting the behaviour again is what makes the window server
    /// re-add it; the empty value in between is what makes it notice.
    private func rejoinSpaces() {
        for strip in strips where !strip.isSteppedAside {
            strip.panel.collectionBehavior = []
            strip.panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            // And make sure it is a member of the Space its *own* display is showing — the collection
            // behaviour lapses when a Space is added, and that is a bar missing from a desktop.
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            if let id = (strip.screen.deviceDescription[key] as? NSNumber)?.uint32Value {
                Spaces.join(CGWindowID(strip.panel.windowNumber), to: Spaces.currentSpace(of: id))
            }
        }
    }

    /// A snap in the corner of the eye reads as a glitch; a short fade reads as a transition.
    private func fade(_ panel: NSPanel, to alpha: CGFloat, then work: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.allowsImplicitAnimation = true
            panel.animator().alphaValue = alpha
        } completionHandler: {
            work?()
        }
    }

    /// Where a double-click should put a window: the display it is on, cut at that display's bar.
    private func updateZoomTarget() {
        // Accessibility's origin is the top of the *main* display for every screen, so the flip uses
        // one height for all of them. Using the window's own screen put a window on a second display
        // at y = 0, which is 167 points above where it belongs.
        let top = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.maxY
            ?? NSScreen.main?.frame.maxY ?? 0
        mouse.zoom.update(regions: strips.map { strip in
            let cocoa = Zoom.maximized(visible: strip.screen.visibleFrame,
                                       strip: Geometry.shownFrame(on: strip.screen))
            return (strip.screen.frame, Zoom.accessibility(cocoa, screenMaxY: top))
        }, mainMaxY: top)
    }

    /// The pager in every strip, on or off. Per strip, because the desktops belong to a display.
    private func updatePager() {
        // Hidden in the bar is not drawn, so there is nothing to keep up to date: the watcher stops
        // rather than reading the window server once a second for a row nobody can see.
        let on = Feature.pager.isUnlocked && settings.pager
            && !settings.hiddenModules.contains(BarModule.pager.rawValue)
        for strip in strips {
            strip.pager.show(on, display: Self.displayID(of: strip.screen), screen: strip.screen)
        }
    }

    /// The display a screen stands for: the window server's id, not AppKit's.
    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }

    /// Hand each rule what it should read on the next event, and start or stop the tap that carries
    /// them: it exists while any rule wants it. One function because the tap is shared — each module's
    /// switch is still its own, and nothing here reaches into another module's rule.
    private func updateRules() {
        let mover = Feature.windowMove.isUnlocked && settings.windowMove
        // Resizing is part of the window module, not a module of its own: the module's switch turns it
        // on, its chord is what has to be held, and the option under it decides whether it answers.
        let resizer = mover && settings.windowResize
        let switching = Feature.switcher.isUnlocked && settings.switcher
        let launching = Feature.launcher.isUnlocked && settings.launcher
        mouse.move.update(chord: settings.windowMoveChord, reach: settings.windowMoveReach,
                          zoomsDoubleClicks: settings.doubleClickZoom,
                          focusOnDrag: settings.windowMoveFocus, enabled: mover)
        mouse.resize.update(enabled: resizer, chord: settings.windowMoveChord)
        mouse.zoom.setEnabled(settings.doubleClickZoom)
        switcher.configure(enabled: switching, chord: settings.switcherChord,
                           style: settings.switcherStyle, entry: settings.switcherEntries,
                           order: settings.switcherOrder)
        // A shortcut's chord is its place in the list, so the list itself is what the tap holds.
        launcher.configure(enabled: launching, entries: settings.launchers)
        // Two taps, two levels, two reasons: the mouse one sits where a mouse event is still a mouse
        // event, the key one upstream of the system's hotkeys. Each runs only while a rule of its own
        // kind wants it.
        if settings.doubleClickZoom || mover || resizer {
            mouse.start()
        } else {
            mouse.stop()
        }
        // ⌘⇥ is the system's, and no event tap can take it — so while the switcher is on that chord,
        // the system's own binding is switched off (`SystemHotKey`) and switched back on the moment it
        // is not needed. Nothing else in the app writes anything outside its own preferences.
        let takesSystemShortcut = switching && settings.switcherChord.takesSystemShortcut
        SystemHotKey.setEnabled(SystemHotKey.appSwitcher, !takesSystemShortcut)

        // One tap, two modules: it runs while either wants a key, and stops when neither does.
        if switching || launching {
            keys.start()
        } else {
            keys.stop()
        }
    }

    /// Puts the system's ⌘⇥ back when the process is told to stop.
    ///
    /// `launchctl bootout`, a logout and a plain `kill` all arrive as SIGTERM, and none of them runs
    /// `applicationWillTerminate`. The symbolic hotkey is the one thing this app changes outside its own
    /// preferences and it would outlive the process, so the signal is caught and handled.
    private func restoreOnTermination() {
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            // The queued frame writes go with the process otherwise, and the frame a second
            // double-click would put back is the thing that makes the rule survive a restart.
            ZoomTap.flushSaved()
            SystemHotKey.setEnabled(SystemHotKey.appSwitcher, true)
            self.volume.stop()
            exit(0)
        }
        source.resume()
        signal(SIGTERM, SIG_IGN)
        termination = source
    }

    /// Re-applies the current frame, for a height change or a display change.
    private func relayout() {
        // The buttons report their places again after this, and a drag holding the old ones would
        // drop into the wrong slot.
        for strip in strips { strip.drag.cancel() }
        updateZoomTarget()
        for strip in strips where !strip.isSteppedAside {
            strip.panel.setFrame(strip.isShown ? Geometry.shownFrame(on: strip.screen)
                                               : Geometry.hiddenFrame(on: strip.screen),
                                 display: true)
        }
    }

    @objc private func screenParametersChanged() {
        // A display plugged in or unplugged is a different set of bars, not a moved one.
        rebuildIfNeeded()
        rejoinSpaces()
        relayout()
        // The screen list is briefly wrong while a Space opens or closes, and a relayout that
        // lands in that window is what parked the bar off screen. One more pass costs nothing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.relayout() }
    }
}
