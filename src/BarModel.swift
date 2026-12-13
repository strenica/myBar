import AppKit
import Combine

/// One application's place in the bar: the windows it has right now, and whether it is pinned.
struct BarItem: Identifiable {
    /// A bundle identifier — a place outlives the process that held it.
    let id: String
    let name: String
    let icon: NSImage?
    let url: URL?
    let windows: [TaskWindow]
    /// Pinned items keep their place with no windows, drawn as the icon alone; clicking starts them.
    let isPinned: Bool
}

final class BarModel: ObservableObject {
    /// The bar, left to right: one entry per application, in the order the user dragged them into.
    @Published private(set) var items: [BarItem] = []
    /// Running applications with no window, drawn at the right end.
    @Published private(set) var tray: [TrayApp] = []
    @Published private(set) var trusted: Bool = AX.trusted

    /// Set while the panel is off-screen: nobody can be looking at the bar, so polling the
    /// accessibility tree is pure waste.
    var isPaused = false {
        // A poll that never ran cannot say what closed: whatever happened while the bar was away is
        // not a click on a window, and quitting an application for it minutes later would be a
        // surprise. The next poll starts the comparison afresh.
        didSet { if isPaused { previouslyShown = []; pendingQuit.removeAll() } }
    }

    /// The applications that had a window on the bar at the last poll. Quitting on the last window
    /// needs the difference between two polls, and this is the half that has to be remembered.
    private var previouslyShown: Set<pid_t> = []

    /// Applications that have just lost their last window, and when to stop asking about them.
    ///
    /// The two sources do not go empty at the same instant: the bar's own list has been seen to drop
    /// a window a poll before Accessibility stopped reporting it, and checking only in the poll that
    /// noticed the close meant the answer was "still has a window" and the question was never asked
    /// again. Each pid gets a couple of seconds of polls instead.
    private var pendingQuit: [pid_t: Date] = [:]
    private static let pendingQuitLifetime: TimeInterval = 2.5

    private var stableOrder = StableOrder()
    /// The bar's order while it is showing one button per window. Not persisted: a window's identity
    /// does not outlive the window, so neither can an arrangement built from it.
    private var windowOrder: [String] = []

    /// Whether the bar's places are applications or windows.
    private var unit: BarOrder.Unit { Settings.shared.groupByApp ? .application : .window }

    /// The order list in use: `barOrder` for applications, this session's own for windows.
    private var currentOrder: [String] {
        Settings.shared.groupByApp ? Settings.shared.barOrder : windowOrder
    }
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var pendingRefresh: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    init() {
        refresh()
        // Window lists emit no notification when a window is opened, retitled or minimized,
        // so a poll is the only complete trigger. Documented cost: one AX round trip per app
        // per tick.
        let timer = Timer(timeInterval: 0.7, repeats: true) { [weak self] _ in self?.refresh() }
        // A tenth of a second of slack lets the system run this timer with another wake-up instead
        // of on its own; the cadence the user sees is unchanged.
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // The application set is what the poll reads through; only a launch or a
                // termination can change it.
                if name == NSWorkspace.didLaunchApplicationNotification
                    || name == NSWorkspace.didTerminateApplicationNotification {
                    TaskWindow.runningApplicationsChanged()
                }
                // A window that went away with the Space was not closed. Accessibility reports the
                // desktop in front and nothing else, so without this a Space switch reads as every
                // application on the desktop you just left having lost its last window — and the
                // quit rule would act on that. One poll of amnesia, the same as a pause.
                if name == NSWorkspace.activeSpaceDidChangeNotification {
                    self?.previouslyShown = []
                    self?.pendingQuit.removeAll()
                }
                self?.scheduleRefresh()
            })
        }

        // A pin, or the grouping the bar is drawn with, can be changed from the settings window.
        Settings.shared.$pinnedApps
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                // `@Published` fires in `willSet`; one turn later the list is the new one.
                DispatchQueue.main.async { self?.refresh() }
            }
            .store(in: &cancellables)

        Settings.shared.$currentSpaceOnly
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                // `@Published` fires in `willSet`; one turn later the list is the new one.
                DispatchQueue.main.async { self?.refresh() }
            }
            .store(in: &cancellables)

        Settings.shared.$groupByApp
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] grouped in
                DispatchQueue.main.async {
                    // One button per window keeps its own order, and the app order says nothing about
                    // which of an application's windows goes where. Start from what is on the bar, so
                    // flipping the switch does not shuffle it.
                    if !grouped { self?.seedWindowOrder() }
                    self?.refresh()
                }
            }
            .store(in: &cancellables)
    }

    deinit {
        timer?.invalidate()
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach { center.removeObserver($0) }
    }

    /// One notification burst — launching an app posts its launch, its activation and often a
    /// Space change — would otherwise cost three full list passes. The pass lands a moment later
    /// instead, which is still well inside a frame of what the poll would have shown.
    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    func refresh() {
        pendingRefresh?.cancel()
        pendingRefresh = nil
        guard !isPaused else { return }
        let nowTrusted = AX.trusted
        if nowTrusted != trusted { trusted = nowTrusted }

        guard nowTrusted else {
            if !items.isEmpty { items = [] }
            previouslyShown = []
            return
        }

        var next = TaskWindow.list(trusted: nowTrusted)
        // Accessibility already leaves out the windows of the other desktops, but it is not the only
        // word: a window the window server puts on another desktop gets no button, and one nothing can
        // place keeps the button it had.
        if Settings.shared.currentSpaceOnly { next = Spaces.onActiveSpace(next) }
        if Settings.shared.keepOrder {
            next = stableOrder.apply(next)
        }

        // Which applications had a window a moment ago and have none now. Read before the new list
        // becomes the old one.
        let shown = Set(next.map(\.pid))
        let closed = previouslyShown.subtracting(shown)
        previouslyShown = shown

        let entries = entries(for: next, order: currentOrder)
        if !Self.sameItems(entries, items) { items = entries }

        // Anything running with no window on the bar belongs in the tray, not in the row: the row is
        // one button per window and nothing else.
        var trayApps = Settings.shared.showTray
            ? TaskWindow.windowless(covered: shown,
                                    pinned: Set(Settings.shared.pinnedApps),
                                    includeFinder: Settings.shared.trayIncludesFinder)
            : []
        // An application with nothing on this desktop is not the same thing as one with no window:
        // Accessibility leaves out the windows on the other desktops, so without this the tray claims
        // a busy application has nothing open. Off, the bar describes this desktop and nothing else.
        if Settings.shared.currentSpaceOnly, !trayApps.isEmpty {
            let elsewhere = Spaces.onOtherDesktops(among: Set(trayApps.map(\.id)))
            if !elsewhere.isEmpty { trayApps.removeAll { elsewhere.contains($0.id) } }
        }
        if !Self.sameTray(trayApps, tray) { tray = trayApps }

        // An application the bar has just watched lose its last window, with nothing left open at all.
        // Two sources have to agree: Accessibility lists no window (a palette or a hidden panel is
        // still a window) and the window server draws nothing for it. Accessibility alone is not
        // enough — it has been seen answering an empty list for an application whose window was on
        // the screen.
        if Settings.shared.quitWhenLastWindowCloses {
            let now = Date()
            for pid in closed { pendingQuit[pid] = now.addingTimeInterval(Self.pendingQuitLifetime) }
            // A window came back: there is nothing to end.
            for pid in shown { pendingQuit.removeValue(forKey: pid) }
            pendingQuit = pendingQuit.filter { $0.value > now }
            if !pendingQuit.isEmpty {
                let asking = Set(pendingQuit.keys)
                let empty = AX.withoutWindows(among: asking)
                // Only an application Accessibility says has no window *and* that the bar watched lose
                // one can be a target; when there is none, the window-server scan cannot change the
                // answer and this used to pay for it on every poll of the 2.5 s after a close.
                let suspects = asking.intersection(empty)
                if !suspects.isEmpty {
                    let targets = LastWindow.quitTargets(closed: suspects, noWindows: empty,
                                                         onScreen: Occlusion.onScreenPIDs(), own: getpid())
                    for pid in targets {
                        pendingQuit.removeValue(forKey: pid)
                        NSRunningApplication(processIdentifier: pid)?.terminate()
                    }
                }
            }
        } else if !pendingQuit.isEmpty {
            pendingQuit.removeAll()
        }
    }

    // MARK: pins

    /// Pin or unpin the application a window belongs to.
    func togglePin(for window: TaskWindow) {
        guard let bundle = window.bundleID else { return }
        apply(Pins.toggled(Settings.shared.pinnedApps, bundle))
    }

    func unpin(_ item: BarItem) {
        apply(Pins.toggled(Settings.shared.pinnedApps, item.id))
    }

    /// One way into the pin list, so every route that changes it writes the defaults and redraws.
    private func apply(_ pins: [String]) {
        guard pins != Settings.shared.pinnedApps else { return }
        Settings.shared.pinnedApps = pins
        refresh()
    }

    // MARK: the order of the bar

    /// Drag an entry onto another: it takes that place. `target` nil means the empty part of the bar,
    /// which puts it last.
    ///
    /// The order that is written is the one on screen, with anything the list has never held appended
    /// — so an entry can be dragged before it has ever been in `barOrder`, and no entry is lost from
    /// the list by a drag.
    @discardableResult
    func move(_ key: String, before target: String?) -> Bool {
        var order = currentOrder
        let held = Set(order)
        for entry in items where !held.contains(entry.id) { order.append(entry.id) }

        let next: [String]
        if let target {
            next = BarOrder.moved(order, moving: key, before: target)
        } else {
            next = BarOrder.movedToEnd(order, moving: key)
        }
        guard next != currentOrder else { return false }
        let before = items.map(\.id)
        if Settings.shared.groupByApp {
            Settings.shared.barOrder = next
        } else {
            windowOrder = next
        }
        // Reorder what is already on the bar. Reading the window list again here would put an
        // Accessibility pass inside the gesture — one round trip per application — which is what
        // makes a drag stutter at the moment the order changes. The poll that follows picks up
        // anything that changed underneath.
        relayout(order: next)
        scheduleRefresh()
        // Writing the defaults is not the same as moving anything: the first drag on a bar whose
        // order has never been written materialises the order it already had. A press that moved no
        // button is still a click.
        return items.map(\.id) != before
    }

    /// Take the order the bar is showing as the starting point for one place per window.
    private func seedWindowOrder() {
        windowOrder = items.flatMap { item -> [String] in
            item.windows.isEmpty ? [item.id] : item.windows.map { BarOrder.key($0, unit: .window) }
        }
    }

    /// Rebuild the entries from the windows already on the bar, in `order`.
    private func relayout(order: [String]) {
        let entries = entries(for: items.flatMap(\.windows), order: order)
        if !Self.sameItems(entries, items) { items = entries }
    }

    /// The bar's entries for a window list, in `order`.
    private func entries(for windows: [TaskWindow], order: [String]) -> [BarItem] {
        BarOrder.layout(windows: windows,
                        order: order,
                        pinned: Settings.shared.pinnedApps,
                        unit: unit)
            .map { group in
                let facts = Self.facts(for: group.key, running: group.windows.first)
                return BarItem(id: group.key,
                               name: facts.name,
                               icon: facts.icon,
                               url: facts.url,
                               windows: group.windows,
                               isPinned: group.isPinned)
            }
    }

    /// The buttons one display's bar shows.
    ///
    /// With `perDisplayRows` on, a bar is about its own screen: a window whose middle is on another
    /// display has no button here. A window that cannot be placed — one that would not report its
    /// frame — keeps its button on every bar, because a window whose button disappears is a window the
    /// user cannot reach from the bar at all.
    func items(on display: CGDirectDisplayID?) -> [BarItem] {
        guard Settings.shared.perDisplayRows, let display else { return items }
        let windows = items.flatMap(\.windows)
        let screens = NSScreen.screens
        let mine = windows.filter { Bars.onDisplay($0.frame, display, screens: screens) }
        guard mine.count != windows.count else { return items }
        return entries(for: mine, order: currentOrder)
    }

    /// Run a click on the button showing `windowID`.
    ///
    /// The button's click arrives as a closure built when the view last laid out, and a place's
    /// closure is deliberately not part of what the drag compares — so that closure can be holding a
    /// window as it was several polls ago. The decision is "minimize this window or bring it
    /// forward", which is worthless if the window's state is stale: a second click looked like a
    /// first click, and a minimized window was never brought back. So the button passes an id and the
    /// state is read now.
    func click(windowID: UInt, clickToMinimize: Bool) {
        refresh()
        guard let window = items.lazy.flatMap(\.windows).first(where: { $0.id == windowID }) else { return }
        window.clicked(clickToMinimize: clickToMinimize)
        refresh()
    }

    // MARK: the tray

    /// Bring an application from the tray forward.
    func activate(_ app: TrayApp) {
        NSRunningApplication(processIdentifier: app.id)?.activate()
        // Finder has no window to come forward, so activating it looks like nothing happened. Opening
        // the home folder is what the Dock does when its tile is clicked with no window open.
        if app.bundleID == "com.apple.finder" {
            NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser)
        }
        scheduleRefresh()
    }

    func quit(_ app: TrayApp) {
        NSRunningApplication(processIdentifier: app.id)?.terminate()
        scheduleRefresh()
    }

    /// Pinning an application that has no window: it leaves the tray and takes a place in the row.
    func pin(_ app: TrayApp) {
        guard let bundle = app.bundleID else { return }
        apply(Pins.toggled(Settings.shared.pinnedApps, bundle))
    }

    /// A pinned application with no windows is a launcher: start it.
    func open(_ item: BarItem) {
        guard let url = item.url else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: facts about an entry with no windows

    /// What the bar needs to draw a pinned entry that is not running: its name, its icon and where to
    /// launch it. Kept, because resolving a bundle identifier reads the disk and the poll runs every
    /// 0.7 s.
    private static var diskFacts: [String: (name: String, icon: NSImage?, url: URL?)] = [:]

    private static func facts(for id: String, running: TaskWindow?) -> (name: String, icon: NSImage?, url: URL?) {
        let onDisk = diskFacts[id] ?? {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            let name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? id
            let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
            let facts = (name: name, icon: icon, url: url)
            diskFacts[id] = facts
            return facts
        }()
        guard let running else { return onDisk }
        return (running.appName, running.icon, onDisk.url)
    }

    private static func sameTray(_ a: [TrayApp], _ b: [TrayApp]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.id == $1.id && $0.name == $1.name }
    }

    private static func sameItems(_ a: [BarItem], _ b: [BarItem]) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).allSatisfy { left, right in
            left.id == right.id
                && left.name == right.name
                && left.isPinned == right.isPinned
                && left.windows.count == right.windows.count
                && zip(left.windows, right.windows).allSatisfy { one, two in
                    // Includes the frame: a window that moved to another display has to redraw, or its
                    // button stays on the bar it left until something else changes.
                    Bars.sameButton(Bars.Button(one), Bars.Button(two))
                }
        }
    }
}
