import Foundation

/// The order the switcher's entries come in.
///
/// Separate from the layout on purpose: which windows are listed and how they are drawn are different
/// questions, and every combination of the two should work.
enum SwitchOrder: String, CaseIterable, Identifiable {
    /// The window in front first, then the rest in the order the running applications are in — which is
    /// launch order, not anything more meaningful. What the panel has always done.
    case asTheyCome
    /// Most recently used application first, each application's windows in its own front-to-back
    /// order. macOS knows who is in front now and nothing about before that, so this order comes from
    /// `RecentApps`, which records every activation.
    case recent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .asTheyCome: return "As they come"
        case .recent: return "Most recent"
        }
    }

    var summary: String {
        switch self {
        case .asTheyCome:
            return "The window in front first, then the rest in the order their applications are running."
        case .recent:
            return "The application you were last in first, then the one before that: the order of your own working. Each application's windows keep the order they are stacked in, so the window you used last is top of its group."
        }
    }
}

/// What one entry of the panel stands for.
enum SwitchEntry: String, CaseIterable, Identifiable {
    /// One entry per window, which is the point of the bar and therefore the default.
    case window
    /// One entry per application — its front window, with how many windows it stands for. The system
    /// switcher's shape, drawn in this panel.
    case app

    var id: String { rawValue }

    var title: String {
        switch self {
        case .window: return "Every window"
        case .app: return "One per application"
        }
    }

    var summary: String {
        switch self {
        case .window:
            return "One entry per window: two windows of one application are two entries, which is what telling them apart needs."
        case .app:
            return "One entry per application: its front window, with a count when it has more than one. Choosing it raises that application, exactly as the window entry would."
        }
    }
}

/// How a flat list of windows becomes the order the panel walks through.
///
/// Plain data, apart from the recorder: both halves are the kind of thing that looks right and is wrong
/// in a way nothing shows until an application has two windows or a fourth one was used last, and both
/// can be checked without windows.
enum SwitchArrange {
    /// The windows in the order the panel should list them.
    ///
    /// `recency` is the bundle identifiers of the applications last in front, most recent first. An
    /// application missing from it — never activated since the bar started — sorts after every one that
    /// is in it, and the sort is stable, so windows that compare equal keep the order they arrived in.
    static func ordered(_ windows: [TaskWindow], by order: SwitchOrder, recency: [String]) -> [TaskWindow] {
        switch order {
        case .asTheyCome:
            // Front window first, and the rest exactly as they came: `isFrontmost` marks one window, the
            // one the user is looking at, and it is where the first Tab press has to land.
            return windows.filter(\.isFrontmost) + windows.filter { !$0.isFrontmost }
        case .recent:
            var rank: [String: Int] = [:]
            for (position, bundle) in recency.enumerated() where rank[bundle] == nil {
                rank[bundle] = position
            }
            let unknown = recency.count
            return windows.enumerated().sorted { left, right in
                let a = rank[left.element.bundleID ?? ""] ?? unknown
                let b = rank[right.element.bundleID ?? ""] ?? unknown
                guard a == b else { return a < b }
                // Inside one application the window in front leads, and the rest keep the order macOS
                // lists them in. That list is not z-order — measured on Helium: two windows, the
                // focused one second — so the flag is the only honest thing to go on past the first.
                guard left.element.isFrontmost == right.element.isFrontmost else {
                    return left.element.isFrontmost
                }
                return left.offset < right.offset
            }.map(\.element)
        }
    }

    /// One entry per application, in the order the windows came in: the first window seen for an
    /// application stands for it, and the count says how many it stands for.
    static func folded(_ windows: [TaskWindow]) -> [(window: TaskWindow, count: Int)] {
        var order: [pid_t] = []
        var first: [pid_t: TaskWindow] = [:]
        var count: [pid_t: Int] = [:]
        for window in windows {
            if first[window.pid] == nil {
                order.append(window.pid)
                first[window.pid] = window
            }
            count[window.pid, default: 0] += 1
        }
        return order.compactMap { pid in
            guard let window = first[pid], let total = count[pid] else { return nil }
            return (window: window, count: total)
        }
    }
}
