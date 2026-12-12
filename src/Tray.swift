import Foundation

/// Which running applications belong in the tray at the right end of the bar.
///
/// The bar's main row is one button per window, so an application with no window has nothing there.
/// That is what the tray is for: the things that are running and have nothing to show, where they can
/// be brought back or quit instead of being invisible until you press ⌘Tab.
enum Tray {
    /// What the rule needs to know about one running application.
    struct Candidate {
        let pid: pid_t
        let bundle: String?
        let isRegular: Bool
    }

    /// The applications to draw, in the order they were given.
    ///
    /// An application is left out when it has a window on the bar already (`covered`), when it is the
    /// bar itself, when it is pinned (a pin has its own icon in the main row), and when it is not a
    /// normal application at all — agents and background helpers do not belong in a switcher.
    static func visible(_ apps: [Candidate],
                        covered: Set<pid_t>,
                        pinned: Set<String>,
                        own: pid_t,
                        includeFinder: Bool) -> [pid_t] {
        apps.filter { app in
            guard app.isRegular, app.pid != own else { return false }
            guard !covered.contains(app.pid) else { return false }
            if let bundle = app.bundle, pinned.contains(bundle) { return false }
            if !includeFinder, app.bundle == "com.apple.finder" { return false }
            return true
        }.map(\.pid)
    }
}
