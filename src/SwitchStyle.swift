import Foundation

/// How the switcher's panel is drawn: the same windows, four ways.
///
/// The layout is arithmetic rather than a view, for the same reason `SwitchList` is: which tiles fit
/// in a panel, and whether the selected one is one of them, is the part that goes wrong silently and
/// can be checked without windows or a display.
enum SwitchStyle: String, CaseIterable, Identifiable {
    /// One row per window — icon, title, application — stacked. The default, and what a long list of
    /// titles needs.
    case list
    /// One card per window, left to right: icon above the title. Reads across rather than down.
    case cards
    /// A strip of large icons, left to right, with the selected window's title underneath. The
    /// closest thing here to the system switcher.
    case icons
    /// Large icons wrapped into rows, for a desktop with more windows than a strip holds.
    case grid
    /// The windows themselves, as pictures with their titles: what Windows and Linux show when you hold
    /// Alt and Tab. Needs Screen Recording, and shows the application icon until the picture arrives.
    case previews

    var id: String { rawValue }

    var title: String {
        switch self {
        case .list: return "List"
        case .cards: return "Cards"
        case .icons: return "Icons"
        case .grid: return "Grid"
        case .previews: return "Previews"
        }
    }

    var summary: String {
        switch self {
        case .list:
            return "One row per window: icon, title and application name, stacked downwards."
        case .cards:
            return "One card per window, left to right: icon with the title and application underneath."
        case .icons:
            return "Large icons in one row, with the selected window's title underneath."
        case .grid:
            return "Large icons wrapped into rows of five, with the selected window's title underneath."
        case .previews:
            return "Each window's own picture, with its title underneath — the way Alt-Tab looks on Windows. A minimized window has a picture too; without Screen Recording the tiles fall back to the application icon."
        }
    }

    /// What the panel should be for this many windows on a screen this big.
    ///
    /// The width is bounded by the screen and the height follows from the rows, so a panel is never
    /// wider than the display it opens on. Whatever does not fit becomes a second page — see
    /// `SwitchList.start(showing:)` — rather than being drawn off the edge.
    func layout(items: Int, limit: CGSize) -> SwitchLayout {
        let total = max(0, items)
        let room = max(0, limit.width - SwitchLayout.margin)
        switch self {
        case .list:
            // Twelve rows is where a list stops reading as a list and becomes a wall; past that the
            // rest are the next page. It is also shorter than any Mac display.
            let shown = min(total, 12)
            return SwitchLayout(shown: shown, columns: 1, rows: shown,
                                item: CGSize(width: 448, height: 44), footer: false)
        case .cards:
            let item = CGSize(width: 104, height: 92)
            let columns = min(total, Int(room / item.width))
            return SwitchLayout(shown: columns, columns: columns, rows: columns > 0 ? 1 : 0,
                                item: item, footer: false)
        case .icons, .grid, .previews:
            // Icons are 72 pt square; a preview is the window's picture with its title, so it is wider
            // and shorter, and carries its own text — the two icon-only layouts need the footer, the
            // previews do not.
            let item = self == .previews ? CGSize(width: 176, height: 124) : CGSize(width: 72, height: 72)
            let fit = Int(room / item.width)
            // A strip gives up being a strip past ten tiles; a grid and a wall of previews wrap
            // instead, and stop at as many rows as the screen has room for.
            let columns = self == .icons ? min(total, 10, fit) : min(total, 5, fit)
            guard columns > 0 else {
                return SwitchLayout(shown: 0, columns: 0, rows: 0, item: item,
                                    footer: self != .previews)
            }
            let rowsThatFit = max(1, Int((limit.height - 60) / item.height))
            let rows = self == .icons ? 1 : min((total + columns - 1) / columns, rowsThatFit)
            return SwitchLayout(shown: min(total, columns * rows), columns: columns, rows: rows,
                                item: item, footer: self != .previews)
        }
    }
}

/// One panel's worth of a layout: how big each tile is, how they flow, and how many fit.
struct SwitchLayout: Equatable {
    /// How many windows this page draws. The rest are on the next page.
    let shown: Int
    let columns: Int
    let rows: Int
    let item: CGSize
    /// Whether the selected window's title is drawn under the tiles, because they carry no text.
    let footer: Bool

    /// The gap between the panel's edge and its first tile, on every side.
    static let padding: CGFloat = 6
    /// Room left between the panel and the sides of the screen.
    static let margin: CGFloat = 40
    /// The line that names the selected window under an icon-only layout.
    static let footerHeight: CGFloat = 22

    var panel: CGSize {
        CGSize(width: CGFloat(columns) * item.width + 2 * Self.padding,
               height: CGFloat(rows) * item.height + 2 * Self.padding
                   + (footer ? Self.footerHeight : 0))
    }
}
