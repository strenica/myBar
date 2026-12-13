import Foundation

/// The parts of the bar that can be left off, and the one place a price would be asked.
///
/// Each case is a module: its own file, its own rows in the settings, no reach into the bar's
/// drawing. `isUnlocked` is what a licence would answer. Every case answers `true` in this build,
/// and it is asked in exactly two places — the switch that draws the row and the delegate that
/// starts the thing — so charging for a module later is one function body, not a hunt through the
/// app for the checks that were scattered instead.
enum Feature: String, CaseIterable, Identifiable {
    case windowMove

    var id: String { rawValue }

    var title: String {
        switch self {
        case .windowMove: return "Move windows by dragging"
        }
    }

    var summary: String {
        switch self {
        case .windowMove:
            return "Hold the chord and drag a window to move it, the way Alt-drag works on Windows and Linux. A plain drag still belongs to the application."
        }
    }

    /// Whether the licence in hand covers this module.
    var isUnlocked: Bool {
        switch self {
        case .windowMove: return true
        }
    }
}
