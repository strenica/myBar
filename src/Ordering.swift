import Foundation

/// Keeps the task buttons in a fixed order.
///
/// The accessibility API returns an app's windows front-to-back, so focusing a window moves it
/// to the head of the list and a bar drawn straight from that list reshuffles itself under the
/// pointer. This assigns each app and each window a first-seen index and sorts on those, so a
/// button only moves when its window is closed and reopened, or when a genuinely new window
/// appears (which goes to the end).
struct StableOrder {
    private var windowRank: [UInt: Int] = [:]
    private var appRank: [pid_t: Int] = [:]
    private var nextWindowRank = 0
    private var nextAppRank = 0

    mutating func apply(_ windows: [TaskWindow]) -> [TaskWindow] {
        for window in windows {
            if appRank[window.pid] == nil {
                appRank[window.pid] = nextAppRank
                nextAppRank += 1
            }
            if windowRank[window.id] == nil {
                windowRank[window.id] = nextWindowRank
                nextWindowRank += 1
            }
        }

        // Forget closed windows; app ranks are kept for the session so an app keeps its place
        // when its last window is closed and a new one is opened later.
        let live = Set(windows.map(\.id))
        windowRank = windowRank.filter { live.contains($0.key) }

        return windows.sorted { left, right in
            let leftApp = appRank[left.pid] ?? 0
            let rightApp = appRank[right.pid] ?? 0
            if leftApp != rightApp { return leftApp < rightApp }
            return (windowRank[left.id] ?? 0) < (windowRank[right.id] ?? 0)
        }
    }
}
