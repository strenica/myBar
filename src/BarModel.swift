import AppKit

final class BarModel: ObservableObject {
    @Published private(set) var windows: [TaskWindow] = []
    @Published private(set) var trusted: Bool = AX.trusted
    /// Set while an application owns the display. The bar then draws its strip empty instead of
    /// listing windows, so nothing covers the film — but the strip itself stays, because the Dock
    /// is right behind it.
    @Published var isFullscreen = false

    /// Set while the panel is off-screen: nobody can be looking at the bar, so polling the
    /// accessibility tree is pure waste.
    var isPaused = false

    private var stableOrder = StableOrder()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    init() {
        refresh()
        // Window lists emit no notification when a window is opened, retitled or minimized,
        // so a poll is the only complete trigger. Documented cost: one AX round trip per app
        // per tick.
        let timer = Timer(timeInterval: 0.7, repeats: true) { [weak self] _ in self?.refresh() }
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
                self?.refresh()
            })
        }
    }

    deinit {
        timer?.invalidate()
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach { center.removeObserver($0) }
    }

    func refresh() {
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
