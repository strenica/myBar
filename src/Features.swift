import Foundation

/// The parts of the bar that can be left off, and the one place a price would be asked.
///
/// Each case is a module: its own file, its own page in the settings, no reach into the bar's
/// drawing. `isUnlocked` is what a licence would answer. Every case answers `true` in this build,
/// and it is asked in exactly two places — the switch that draws the row and the delegate that
/// starts the thing — so charging for a module later is one function body, not a hunt through the
/// app for the checks that were scattered instead.
enum Feature: String, CaseIterable, Identifiable {
    case windowMove
    case windowResize
    case switcher
    case appVolume

    var id: String { rawValue }

    var title: String {
        switch self {
        case .windowMove: return "Move windows by dragging"
        case .windowResize: return "Resize windows by right-dragging"
        case .switcher: return "Switch windows from the keyboard"
        case .appVolume: return "Set a volume for each application"
        }
    }

    var summary: String {
        switch self {
        case .windowMove:
            return "Hold the chord and drag a window to move it, the way Alt-drag works on Windows and Linux. A plain drag still belongs to the application."
        case .windowResize:
            return "Right-drag a window to resize it. The corner or side you press decides which edges follow the pointer; pressed in the middle, the window grows and shrinks around its own centre. A right-click that does not move is still a right-click, so menus are unchanged."
        case .switcher:
            return "Hold the chord and tap Tab for a panel of the windows on this screen, on the current desktop: the window in front first, then the order the bar shows. Tab again to move, Shift-Tab to go back, and let go of the chord's modifier to switch. Command + Tab works by switching the system's own binding off while this module is on it; Option + Tab needs nothing from the system."
        case .appVolume:
            return "One level per application, the way a Windows mixer has it: a slider for each thing that makes a sound, remembered for that application after it quits. macOS cannot do this itself — there is no per-application volume anywhere in it — so each application at less than full is captured through a CoreAudio process tap and mixed back at its own level. Needs macOS 14.2 and the audio-capture permission."
        }
    }

    /// Whether the licence in hand covers this module.
    var isUnlocked: Bool {
        switch self {
        case .windowMove: return true
        case .windowResize: return true
        case .switcher: return true
        case .appVolume: return true
        }
    }
}
