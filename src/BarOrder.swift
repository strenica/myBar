import Foundation

/// The bar's order: one entry per application, in the order the user dragged the buttons into.
///
/// A pin is an application that keeps its entry when it has no windows, so pins and ordinary buttons
/// are the same kind of entry and one drag can put either of them anywhere. Nothing here sorts pins
/// to the front — pinning changes what an entry means, never where it is.
enum BarOrder {
    /// What a button's place is keyed on. A bundle identifier outlives the process; an application
    /// that reports none is grouped by pid, which is only good for as long as it runs.
    static func key(_ window: TaskWindow) -> String {
        window.bundleID ?? "pid:\(window.pid)"
    }

    /// One application's place in the bar.
    struct Group {
        let key: String
        let windows: [TaskWindow]
        let isPinned: Bool
    }

    /// The groups, in the order they are drawn.
    ///
    /// `order` is what the user built by dragging. An entry with neither windows nor a pin is left
    /// out but kept in the list, so an application that quit and comes back lands where it was.
    /// Anything with windows that the list has never seen is appended in the order it arrived, which
    /// is `StableOrder`'s first-sight order.
    static func layout(windows: [TaskWindow], order: [String], pinned: [String]) -> [Group] {
        let pins = Set(pinned)
        var grouped: [String: [TaskWindow]] = [:]
        var arrived: [String] = []
        for window in windows {
            let key = Self.key(window)
            if grouped[key] == nil { arrived.append(key) }
            grouped[key, default: []].append(window)
        }

        var seen = Set<String>()
        var sequence: [String] = []
        for key in order where grouped[key] != nil || pins.contains(key) {
            if seen.insert(key).inserted { sequence.append(key) }
        }
        for key in arrived where seen.insert(key).inserted {
            sequence.append(key)
        }
        // A pin the list has never seen has no windows by definition, and it goes last rather than
        // in front of buttons that were already there.
        for key in pinned where seen.insert(key).inserted {
            sequence.append(key)
        }

        return sequence.map {
            Group(key: $0, windows: grouped[$0] ?? [], isPinned: pins.contains($0))
        }
    }

    /// The order after dragging `moving` onto `target`: it takes the target's place.
    ///
    /// A key already immediately before its target is left alone, because a drag reports the drop on
    /// the same neighbour on every mouse move and rewriting the defaults each time churns the bar
    /// under the pointer.
    static func moved(_ order: [String], moving: String, before target: String) -> [String] {
        guard moving != target,
              let from = order.firstIndex(of: moving),
              let to = order.firstIndex(of: target),
              from + 1 != to else { return order }
        var result = order
        result.remove(at: from)
        // Taking an earlier key out shifts the target one place to the left.
        result.insert(moving, at: from < to ? to - 1 : to)
        return result
    }

    /// The order after dragging `moving` onto the empty part of the bar: it goes last. Without this
    /// the last button could never be reached — a drop always lands *in front of* its target.
    static func movedToEnd(_ order: [String], moving: String) -> [String] {
        guard let from = order.firstIndex(of: moving), from != order.count - 1 else { return order }
        var result = order
        result.remove(at: from)
        result.append(moving)
        return result
    }
}
