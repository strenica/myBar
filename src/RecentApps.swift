import AppKit

/// Which application was in front, most recently first.
///
/// macOS answers "who is in front now" and nothing about before that, so the order the user has been
/// working in is recorded here: every activation goes to the front of the list, and the switcher reads
/// it when a window list is wanted in that order. An application's own windows are not recorded
/// separately — macOS stacks them front to back, so the last one used is already the first of its
/// group.
final class RecentApps {
    static let shared = RecentApps()

    /// Bundle identifiers, most recent first. Bounded, so an application nobody has activated for a
    /// long time sorts after the remembered ones instead of being remembered forever.
    private(set) var order: [String] = []

    private var watcher: NSObjectProtocol?
    private static let remembered = 24

    /// Begin recording. Idempotent, so nothing has to care whether it was called already.
    func start() {
        guard watcher == nil else { return }
        note(NSWorkspace.shared.frontmostApplication)
        watcher = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.note(app)
        }
    }

    func note(_ app: NSRunningApplication?) {
        guard let bundle = app?.bundleIdentifier else { return }
        note(bundle)
    }

    /// A bundle identifier rather than a pid: an application that quits and comes back keeps the place
    /// it had, and it is the same identity a pin is stored as.
    func note(_ bundle: String) {
        guard !bundle.isEmpty else { return }
        order.removeAll { $0 == bundle }
        order.insert(bundle, at: 0)
        if order.count > Self.remembered {
            order.removeLast(order.count - Self.remembered)
        }
    }
}
