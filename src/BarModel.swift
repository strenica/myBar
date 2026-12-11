import AppKit

final class BarModel: ObservableObject {
    @Published private(set) var windows: [TaskWindow] = []
    @Published private(set) var trusted: Bool = AX.trusted

    /// Set while the panel is off-screen: nobody can be looking at the bar, so polling the
    /// accessibility tree is pure waste.
    var isPaused = false

    /// The display the bar is on and how tall it is. Nil while the bar is away because an
    /// application owns the display, where there is nothing left to dodge.
    var barStrip: (() -> (screen: NSScreen, barHeight: CGFloat)?)?
    /// Fired when the answer changes: is some window sitting on the bar?
    var onOverlap: ((Bool) -> Void)?

    private var lastOverlap = false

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
        if let strip = barStrip?() {
            let overlap = Overlap.anyWindow(next, on: strip.screen, barHeight: strip.barHeight)
            if overlap != lastOverlap {
                lastOverlap = overlap
                onOverlap?(overlap)
            }
        }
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
