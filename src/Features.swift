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
    case switcher
    case appVolume
    case pager
    case launcher

    var id: String { rawValue }

    var title: String {
        switch self {
        case .windowMove: return "Move and resize windows by dragging"
        case .switcher: return "Switch windows from the keyboard"
        case .appVolume: return "Set a volume for each application"
        case .pager: return "A pager of the desktops"
        case .launcher: return "Open windows from a shortcut"
        }
    }

    var summary: String {
        switch self {
        case .windowMove:
            return "Hold the chord and drag a window to move it, the way Alt-drag works on Windows and Linux — or hold it and right-drag to resize it. A plain drag, and a plain right-click, still belong to the application."
        case .switcher:
            return "Hold the chord and tap Tab for a panel of the windows on this screen, on the current desktop: the window in front first, then the order the bar shows. Tab again to move, Shift-Tab to go back, and let go of the chord's modifier to switch. Command + Tab works by switching the system's own binding off while this module is on it; Option + Tab needs nothing from the system."
        case .pager:
            return "This display's desktops as a row of numbered cells at the left end of the bar, the one in front filled with the accent colour: a click takes you to another. The cells keep their places — a desktop seen once stays where it was — so an icon never moves under the pointer. Reads the window server, so it needs nothing from the system: no Accessibility grant, no screen recording."
        case .launcher:
            return "A chord per application opens a window of it: a Finder window on a folder, a terminal in one, three of them if the entry asks for three — on the desktop you are on, with the application brought forward. A window here is a folder opened with an application, so nothing is controlled and nothing new has to be granted: LaunchServices opens the folder and the application makes its own window. The buttons in the bar need nothing at all; the chords need the same Accessibility grant as everything else here. A shortcut opens a folder or a web address — google.com is enough — and New window asks a Chromium browser for a fresh window at it rather than a tab. The chord is yours: press ⌘E and ⌘E is the shortcut, in every application. Finder is the one application that reuses the window it already has for a folder, on whichever desktop that window sits, so a Finder shortcut is made by opening a window on an empty folder and pointing it at the real one: a new window on this desktop every press, and one Automation grant for Finder, once."
        case .appVolume:
            return "One level per application, the way a Windows mixer has it: a slider for each thing that makes a sound, remembered for that application after it quits. macOS cannot do this itself — there is no per-application volume anywhere in it — so each application at less than full is captured through a CoreAudio process tap and mixed back at its own level. Needs macOS 14.2 and the audio-capture permission."
        }
    }

    /// Whether the licence in hand covers this module.
    var isUnlocked: Bool {
        switch self {
        case .windowMove: return true
        case .switcher: return true
        case .appVolume: return true
        case .pager: return true
        case .launcher: return true
        }
    }
}
