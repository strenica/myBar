import Foundation

/// The bar's order: one entry per application, in the order the user dragged the buttons into.
///
/// A pin is an application that keeps its entry when it has no windows, so pins and ordinary buttons
/// are the same kind of entry and one drag can put either of them anywhere. Nothing here sorts pins
/// to the front — pinning changes what an entry means, never where it is.
enum BarOrder {
    /// What the bar puts in a place: one application, or one window of it.
    enum Unit {
        /// Every window of an application shares a place — the Default.
        case application
        /// Every window gets its own place, so one can be dragged away from its siblings.
        case window
    }

    /// What a button's place is keyed on.
    ///
    /// A bundle identifier outlives the process; an application that reports none is grouped by pid,
    /// which is only good for as long as it runs. A window's place adds the window's own identity
    /// (`CFHash` of its AX element), which does not outlive the window — a bar arranged by window
    /// keeps that arrangement for the session, which is what it can honestly promise.
    static func key(_ window: TaskWindow, unit: Unit) -> String {
        let application = window.bundleID ?? "pid:\(window.pid)"
        switch unit {
        case .application:
            return application
        case .window:
            return "\(application)#\(window.id)"
        }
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
    ///
    /// A pin is an application, so with `unit == .window` every window of a pinned application is
    /// drawn in the pin colour, and the icon-only launcher of a pinned application with no windows
    /// still holds a place under the application's own key.
    static func layout(windows: [TaskWindow],
                       order: [String],
                       pinned: [String],
                       unit: Unit) -> [Group] {
        let pins = Set(pinned)
        var grouped: [String: [TaskWindow]] = [:]
        var arrived: [String] = []
        for window in windows {
            let key = Self.key(window, unit: unit)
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
        // A pin the list has never seen goes last rather than in front of buttons that were already
        // there. With one place per window the pin's own key never matches a window's, so a pinned
        // application that is running would get an icon-only launcher beside its windows.
        // Only one place per window needs it, and that is not the default: the set is an array and
        // a hundred string retains per layout otherwise, for a value nothing reads.
        let running: Set<String> = unit == .window ? Set(windows.compactMap(\.bundleID)) : []
        for key in pinned where !(unit == .window && running.contains(key)) {
            if seen.insert(key).inserted { sequence.append(key) }
        }

        return sequence.map { key in
            let windows = grouped[key] ?? []
            // An entry with no windows is a launcher, and its key is the application's own; any
            // other entry is pinned when the application it belongs to is.
            let isPinned = windows.isEmpty
                ? pins.contains(key)
                : windows.contains { $0.bundleID.map(pins.contains) ?? false }
            return Group(key: key, windows: windows, isPinned: isPinned)
        }
    }

    /// Where a drag that has reached `x` belongs.
    enum Target: Equatable {
        /// In front of this entry.
        case before(String)
        /// At the end of the bar.
        case last
        /// Nothing to move in front of: the dragged entry is all the bar has.
        case nowhere
    }

    /// The entry a pointer at `x` is in front of, from the buttons on screen and the entry being
    /// dragged.
    ///
    /// A button is taken when the pointer crosses its **middle**, which is what makes a drag change
    /// the order once, at the point it looks like it should, instead of flickering in the gaps between
    /// buttons. Past the last button's middle the pointer has gone to the end of the bar. An
    /// application with several windows has several buttons and one place: they are taken together,
    /// from their outer edges.
    static func drop(forX x: CGFloat, places: [(key: String, frame: CGRect)], dragging: String) -> Target {
        var union: [String: CGRect] = [:]
        for place in places where place.key != dragging {
            union[place.key] = union[place.key].map { $0.union(place.frame) } ?? place.frame
        }
        let sorted = union.sorted { $0.value.minX < $1.value.minX }
        let target = sorted.first { x <= $0.value.midX }
        return target.map { .before($0.key) } ?? (sorted.isEmpty ? .nowhere : .last)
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
