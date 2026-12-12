import Foundation

/// Decides which applications to quit because the last window they had has just closed.
///
/// Three sets decide it and each is there to stop a different mistake. `closed` is the bar's own
/// observation — a pid that had a window on the bar a moment ago and has none now — which keeps an
/// application that *started* with no window from being quit before it ever showed anything.
/// `noWindows` is Accessibility's answer for those pids, which keeps an application that still has a
/// palette, a preference panel or any other window the bar does not list from being quit for closing
/// the one it did. `onScreen` is the window server's answer, because Accessibility will occasionally
/// report an empty window list for an application that plainly has a window — one bad answer must not
/// be enough to end somebody's work.
///
/// Nothing here touches a process; the caller does that with the answer.
enum LastWindow {
    /// The pids to quit, lowest pid first so the order is the same every time it runs.
    static func quitTargets(closed: Set<pid_t>, noWindows: Set<pid_t>,
                            onScreen: Set<pid_t>, own: pid_t) -> [pid_t] {
        closed.intersection(noWindows)
            .subtracting(onScreen)
            .filter { $0 != own }
            .sorted()
    }
}
