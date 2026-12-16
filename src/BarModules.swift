import Foundation

/// The things that can sit in the bar itself, to the left of the window buttons.
///
/// A module of its own is a switch and a page; a *bar* module is the same thing with a place in the
/// strip. Kept as its own list rather than as one view per module written into `BarView` so that the
/// order is the user's and a new module appears at the end of it without touching the settings file by
/// hand — which is the whole point of "add custom modules later".
enum BarModule: String, CaseIterable, Identifiable {
    /// The desktops, as a row of little screens.
    case pager
    /// The launcher's shortcuts, as a row of application icons: a click opens the window the chord
    /// would.
    case launcher

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pager: return "The desktops"
        case .launcher: return "The launcher"
        }
    }

    var symbol: String {
        switch self {
        case .pager: return "rectangle.split.2x1"
        case .launcher: return "rectangle.badge.plus"
        }
    }

    /// The modules drawn in the bar: the list in its order, without the ones hidden there.
    ///
    /// Separate from the switches on purpose. A module's switch is what it does — the launcher's
    /// chords, the pager's watching — and hiding is only about the strip: a launcher can open windows
    /// on ⌘E with its icons off the bar. An id nothing knows any more is ignored, the same way
    /// `ordered` ignores one.
    static func visible(_ ordered: [BarModule], hidden: [String]) -> [BarModule] {
        let taken = Set(hidden.compactMap(BarModule.init(rawValue:)))
        return ordered.filter { !taken.contains($0) }
    }

    /// The order the bar draws them in.
    ///
    /// The stored list decides the order for the modules it names. A module it does not name — one added
    /// in a later version — goes on the end rather than being invisible until someone edits a
    /// preferences file, an id nothing knows any more is dropped, and a repeat is kept once.
    static func ordered(_ stored: [String]) -> [BarModule] {
        var seen: Set<BarModule> = []
        var result: [BarModule] = []
        for name in stored {
            guard let module = BarModule(rawValue: name), seen.insert(module).inserted else { continue }
            result.append(module)
        }
        for module in BarModule.allCases where !seen.contains(module) {
            result.append(module)
        }
        return result
    }
}
