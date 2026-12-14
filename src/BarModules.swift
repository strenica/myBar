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

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pager: return "The desktops"
        }
    }

    var symbol: String {
        switch self {
        case .pager: return "rectangle.split.2x1"
        }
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
