import AppKit

final class BarModel: ObservableObject {
    @Published private(set) var windows: [TaskWindow] = []
    @Published private(set) var trusted: Bool = AX.trusted

    /// Set while the panel is off-screen: nobody can be looking at the bar, so polling the
    /// accessibility tree is pure waste.
    var isPaused = false

    private var stableOrder = StableOrder()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var pendingRefresh: DispatchWorkItem?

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
            return
        }

        var next = TaskWindow.list()
        if Settings.shared.keepOrder {
            next = stableOrder.apply(next)
        }
        if !Self.matches(next, windows) {
            windows = next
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
