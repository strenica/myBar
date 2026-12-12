import AppKit
import Combine

/// One application pinned to the bar: its place, and the windows it has right now.
struct PinnedApp: Identifiable {
    /// The bundle identifier — a pin outlives the process it was made from.
    let id: String
    let name: String
    let icon: NSImage?
    let url: URL?
    let windows: [TaskWindow]

    /// A pin with no windows is drawn as the application icon alone, and clicking it starts it.
    var isRunning: Bool { !windows.isEmpty }
}

final class BarModel: ObservableObject {
    /// Windows of applications that have no pin, in the order the bar keeps them.
    @Published private(set) var windows: [TaskWindow] = []
    /// The pinned applications, left to right, running or not.
    @Published private(set) var pinned: [PinnedApp] = []
    @Published private(set) var trusted: Bool = AX.trusted

    /// Set while the panel is off-screen: nobody can be looking at the bar, so polling the
    /// accessibility tree is pure waste.
    var isPaused = false

    /// The pin being dragged, so a drop can tell what to move. Not published: no view draws it.
    var draggingPin: String?

    private var stableOrder = StableOrder()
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
                self?.scheduleRefresh()
            })
        }

        // A pin can also be added or dropped from the settings window.
        Settings.shared.$pinnedApps
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                // `@Published` fires in `willSet`; one turn later the list is the new one.
                DispatchQueue.main.async { self?.refresh() }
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
            if !windows.isEmpty { windows = [] }
            if !pinned.isEmpty { pinned = [] }
            return
        }

        var next = TaskWindow.list()
        if Settings.shared.keepOrder {
            next = stableOrder.apply(next)
        }

        // Pinned applications keep their place whether or not they have windows; everything else
        // follows them in the order the bar already keeps.
        let pinIDs = Settings.shared.pinnedApps
        let (pinnedWindows, loose) = Pins.split(next, pinned: pinIDs)

        let entries = pinIDs.map { id -> PinnedApp in
            let windows = pinnedWindows[id] ?? []
            let facts = Self.facts(forPin: id, running: windows.first)
            return PinnedApp(id: id, name: facts.name, icon: facts.icon, url: facts.url, windows: windows)
        }
        if !Self.samePins(entries, pinned) { pinned = entries }
        if !Self.matches(loose, windows) { windows = loose }
    }

    // MARK: pins

    /// Pin or unpin the application a window belongs to.
    func togglePin(for window: TaskWindow) {
        guard let bundle = window.bundleID else { return }
        apply(Pins.toggled(Settings.shared.pinnedApps, bundle))
    }

    func unpin(_ app: PinnedApp) {
        apply(Pins.toggled(Settings.shared.pinnedApps, app.id))
    }

    /// Move a pin to another pin's place, which is what dragging one onto another does.
    func movePin(_ bundle: String, before target: String) {
        apply(Pins.moved(Settings.shared.pinnedApps, moving: bundle, before: target))
    }

    /// One way into the pin list, so every route that changes it writes the defaults and redraws.
    private func apply(_ pins: [String]) {
        guard pins != Settings.shared.pinnedApps else { return }
        Settings.shared.pinnedApps = pins
        refresh()
    }

    /// A pin with no windows is a launcher: start the application.
    func open(_ app: PinnedApp) {
        guard let url = app.url else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: facts about a pinned application

    /// What the bar needs to draw a pin: its name, its icon and where to launch it. Kept, because
    /// resolving a bundle identifier reads the disk and the poll runs every 0.7 s.
    private static var pinFacts: [String: (name: String, icon: NSImage?, url: URL?)] = [:]

    private static func facts(forPin id: String, running: TaskWindow?) -> (name: String, icon: NSImage?, url: URL?) {
        let onDisk = pinFacts[id] ?? {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            let name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? id
            let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
            let facts = (name: name, icon: icon, url: url)
            pinFacts[id] = facts
            return facts
        }()
        guard let running else { return onDisk }
        return (running.appName, running.icon, onDisk.url)
    }

    private static func samePins(_ a: [PinnedApp], _ b: [PinnedApp]) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).allSatisfy { left, right in
            left.id == right.id
                && left.name == right.name
                && left.windows.count == right.windows.count
                && zip(left.windows, right.windows).allSatisfy { one, two in
                    one.id == two.id && one.title == two.title
                        && one.isFrontmost == two.isFrontmost && one.isMinimized == two.isMinimized
                }
        }
    }

    private static func matches(_ a: [TaskWindow], _ b: [TaskWindow]) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).allSatisfy { left, right in
            left.id == right.id
                && left.title == right.title
                && left.isFrontmost == right.isFrontmost
                && left.isMinimized == right.isMinimized
        }
    }
}
