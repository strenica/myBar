import ApplicationServices
import Foundation

/// Which modifiers a drag has to be holding for it to move a window instead of doing whatever the
/// application does with a drag.
///
/// A set rather than a menu of three: the combinations an application already uses differ per app and
/// per user, so the useful thing is to let the user pick the one their applications leave alone.
/// Only these four modifiers exist in a chord — the rest of `CGEventFlags` is device noise.
struct MoveChord: Equatable {
    static let allowed: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]

    /// The default. Shift is what keeps the chord out of the way: Option alone is a rectangular
    /// selection in Terminal and a duplicate in Figma, Illustrator and Photoshop, and a window mover
    /// that eats those is a window mover people turn off.
    static let optionShift = MoveChord(flags: [.maskAlternate, .maskShift])
    static let option = MoveChord(flags: [.maskAlternate])
    /// The chord macOS is most busy with: Command-drag moves a file instead of copying it in Finder,
    /// duplicates in Illustrator, and Command-Shift extends a selection in most text views.
    static let commandShift = MoveChord(flags: [.maskCommand, .maskShift])

    /// The four modifiers a chord can be made of, in the order macOS writes them, with the name the
    /// settings page puts beside each.
    static let menu: [(key: String, flag: CGEventFlags, name: String)] = [
        ("control", .maskControl, "Control"),
        ("option", .maskAlternate, "Option"),
        ("shift", .maskShift, "Shift"),
        ("command", .maskCommand, "Command")
    ]

    var flags: CGEventFlags

    /// Never empty. A chord with no modifiers would move a window on every drag in every application,
    /// which is not a preference anyone can live with, so an empty or unrecognised set falls back to
    /// the default rather than to nothing.
    init(flags: CGEventFlags) {
        let chord = flags.intersection(MoveChord.allowed)
        self.flags = chord.isEmpty ? MoveChord.optionShift.flags : chord
    }

    /// The four modifiers, in the order macOS writes them in a shortcut: ⌃⌥⇧⌘.
    var title: String {
        var text = ""
        if flags.contains(.maskControl) { text += "⌃" }
        if flags.contains(.maskAlternate) { text += "⌥" }
        if flags.contains(.maskShift) { text += "⇧" }
        if flags.contains(.maskCommand) { text += "⌘" }
        return text
    }

    var isEmpty: Bool { flags.isEmpty }

    /// Every modifier the chord names is held.
    ///
    /// Extra bits are allowed on purpose: the flags carry device-dependent bits nothing sets by
    /// hand (`maskNonCoalesced`, the left/right device bits), so an exact match never held. Only the
    /// four that can appear in a chord are compared, so a chord of Control and Option is not
    /// satisfied by Option alone.
    func tests(_ held: CGEventFlags) -> Bool {
        held.intersection(MoveChord.allowed) == flags
    }

    /// A chord stored by the version that had three of them, by name. Read once, to migrate.
    static func named(_ name: String) -> MoveChord? {
        switch name {
        case "optionShift": return .optionShift
        case "option": return .option
        case "commandShift": return .commandShift
        default: return nil
        }
    }
}

/// How much of a window the chord may grab.
enum MoveReach: String, CaseIterable, Identifiable {
    /// Anywhere on the window — how Alt-drag behaves on Windows and Linux.
    case content
    /// The title bar only: the same band the double-click rule recognises.
    case titleBar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .content: return "Anywhere in the window"
        case .titleBar: return "Title bar only"
        }
    }
}

/// The rule that decides whether a drag belongs to myBar, and where the window goes.
///
/// Plain functions, apart from the tap for the same reason `Zoom` is apart from `ZoomTap`: the
/// decision is the part worth pinning down, and it can be tested without a window server, an
/// event tap or a permission.
enum WindowMove {
    /// Whether this mouse-down starts a drag.
    ///
    /// Never the second click of a pair: a double-click is the double-click rule's — always on a title
    /// bar, and with the chord held anywhere else on the window — and a drag that began on the second
    /// click of one would have nothing to drag by. Without this the mover grabbed the second click of a
    /// chorded double-click on a title bar, and the zoom never saw it.
    ///
    /// `own` is the bar's own process id, and the check is the crash in `ZoomTap` again: an
    /// Accessibility write is carried out by the process that owns the element, so writing a frame
    /// to one of our own windows runs AppKit's window code on the tap thread and traps. The bar's
    /// panels are windows of this process, so a chord held over the bar stays with the bar.
    static func claims(clickState: Int64, flags: CGEventFlags, chord: MoveChord, reach: MoveReach,
                       hit: ZoomHit, pid: pid_t, own: pid_t) -> Bool {
        guard clickState != 2 else { return false }
        guard pid != 0, pid != own else { return false }
        guard chord.tests(flags) else { return false }
        guard hit.window.width > 0, hit.window.height > 0 else { return false }
        switch reach {
        case .content: return true
        case .titleBar: return Zoom.claims(hit)
        }
    }

    /// Whether a chord-held mouse-down is answered with the double-click rule — zoom to the bar, and
    /// the same chord again to put it back — instead of starting a drag.
    ///
    /// Only the second click of a pair, only when the rule is switched on, and never on a title bar:
    /// `ZoomTap` claims title-bar double-clicks itself, so taking the same click twice would zoom and
    /// then unzoom. `reach` decides it too — *title bar only* means the chord touches nothing else,
    /// double-click included.
    static func zoomsOnDoubleClick(clickState: Int64, flags: CGEventFlags, chord: MoveChord,
                                   reach: MoveReach, zoomEnabled: Bool, hit: ZoomHit,
                                   pid: pid_t, own: pid_t) -> Bool {
        guard zoomEnabled, clickState == 2 else { return false }
        guard pid != 0, pid != own else { return false }
        guard hit.window.width > 0, hit.window.height > 0 else { return false }
        guard chord.tests(flags) else { return false }
        guard reach == .content, !Zoom.claims(hit) else { return false }
        return true
    }

    /// Where the window goes while the pointer is at `point`.
    ///
    /// Measured from the frame and the pointer position of the grab, not from the last frame
    /// written. An application that rounds the position it is given — a terminal on a character
    /// grid, a window that snaps to another — would otherwise leave its error behind on every
    /// event, and the window would trail further behind the pointer the longer the drag ran.
    static func moved(_ frame: CGRect, from grab: CGPoint, to point: CGPoint) -> CGRect {
        CGRect(x: frame.minX + (point.x - grab.x), y: frame.minY + (point.y - grab.y),
               width: frame.width, height: frame.height)
    }
}

/// Takes a chord-and-drag before the application sees it and moves the window through
/// Accessibility — Alt-drag, as the Windows and Linux window managers have it.
///
/// Only the window server can drag a window, and it does that when an application's own title bar
/// is pressed, for applications that ask for it; there is no public way to ask it to drag from
/// somewhere else, and none at all for the applications that draw their own chrome. So the
/// mouse-down is swallowed and the position is written once per pointer event. That write is the
/// same cross-process one the title-bar double-click already makes, so what a slow application
/// costs here it already costs there.
final class WindowMoveTap: NSObject {
    /// What a drag is measured from, and what it has written so far.
    private struct Grab {
        let window: AXUIElement
        /// The window's frame when the chord went down. Every later position is computed from this.
        let frame: CGRect
        /// The pointer when the chord went down, in the same coordinates as `frame`.
        let point: CGPoint
        /// The last position written, so a pointer that jitters within a point does not repeat the
        /// round trip.
        var written: CGPoint
    }

    /// Read on the tap thread, written from the main thread when a setting changes — the same split
    /// `ZoomTap` makes with its regions.
    private let state = NSLock()
    private var chord: MoveChord = .optionShift
    private var reach: MoveReach = .content
    /// Whether a chord-held double-click is the double-click rule's. Follows `doubleClickZoom`: a
    /// zoom the user turned off is off for the chord too.
    private var zoomsDoubleClicks = true
    /// Whether a grab brings the window forward. On by default: the press that started the drag was
    /// the click that would have raised it, and one that is swallowed without a raise moves a window
    /// about behind the one in front of it.
    private var focusOnDrag = true
    /// Whether the module is switched on. Read on the tap thread, written from the main thread.
    private var enabled = false

    /// The double-click rule itself, asked for when a chord-held double-click lands away from a title
    /// bar. Set once, before `start()`, by the delegate: it is the same rule and the same remembered
    /// frames as the title-bar double-click, so both answers cannot disagree.
    var zoomByChord: ((CGPoint, (hit: ZoomHit, window: AXUIElement), pid_t) -> Bool)?

    private let ownPID = ProcessInfo.processInfo.processIdentifier

    /// The drag in progress. Only ever touched on the tap thread.
    private var grab: Grab?
    /// A drag whose chord was released partway through. The application never saw the down, so
    /// passing the rest of the gesture on would give it a drag with no beginning: it is swallowed
    /// until the pointer comes up.
    private var swallowing = false

    func update(chord: MoveChord, reach: MoveReach, zoomsDoubleClicks: Bool, focusOnDrag: Bool,
                enabled: Bool) {
        state.lock()
        self.chord = chord
        self.reach = reach
        self.zoomsDoubleClicks = zoomsDoubleClicks
        self.focusOnDrag = focusOnDrag
        self.enabled = enabled
        state.unlock()
    }

    /// Whether this press would even be looked at: the module on and the chord held.
    ///
    /// Asked by the tap that carries the rule, so an ordinary click costs it nothing — the chord is
    /// read once here instead of the hit test being paid for on every press in every application.
    func wants(_ flags: CGEventFlags) -> Bool {
        state.lock()
        defer { state.unlock() }
        return enabled && chord.tests(flags)
    }

    // MARK: the gesture

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        state.lock()
        let enabled = self.enabled
        state.unlock()
        guard enabled else {
            // A grab from before the switch went off would make the next mouse-down look like a drag
            // already in progress. Cleared here, on the thread that reads it.
            grab = nil
            swallowing = false
            return pass
        }

        switch type {
        case .leftMouseDown:
            guard grab == nil else { return pass }
            state.lock()
            let chord = self.chord
            let reach = self.reach
            let zoomsDoubleClicks = self.zoomsDoubleClicks
            let focusOnDrag = self.focusOnDrag
            state.unlock()
            guard chord.tests(event.flags) else { return pass }
            // The hit test walks the application's tree — a web page nests dozens deep — so it
            // runs once per grab, and the frame it returns is what every later event is measured
            // from. Asking again for each pointer event would be one round trip per frame of drag.
            guard let probe = AX.hitTest(at: event.location) else { return pass }
            var pid: pid_t = 0
            AXUIElementGetPid(probe.window, &pid)
            let clickState = event.getIntegerValueField(.mouseEventClickState)
            // A chord-held double-click away from a title bar is the double-click rule's, not a drag.
            if WindowMove.zoomsOnDoubleClick(clickState: clickState, flags: event.flags, chord: chord,
                                             reach: reach, zoomEnabled: zoomsDoubleClicks,
                                             hit: probe.hit, pid: pid, own: ownPID),
               let zoomByChord, zoomByChord(event.location, probe, pid) {
                // The click pair is ours: the second down has gone to the rule, so the up that
                // follows belongs to nobody and is swallowed with it.
                swallowing = true
                return nil
            }
            guard WindowMove.claims(clickState: clickState, flags: event.flags, chord: chord,
                                    reach: reach, hit: probe.hit, pid: pid, own: ownPID)
            else { return pass }
            grab = Grab(window: probe.window, frame: probe.hit.window,
                        point: event.location, written: probe.hit.window.origin)
            // The down being swallowed is the click that would have brought this window forward,
            // so the raise has to happen here or a window in the background slides about behind
            // the one in front of it — unless the user asked for the plain move, which is what
            // someone lining two windows up side by side wants.
            if focusOnDrag { AXUIElementPerformAction(probe.window, kAXRaiseAction as CFString) }
            return nil

        case .leftMouseDragged:
            guard var grab else { return swallowing ? nil : pass }
            state.lock()
            let chord = self.chord
            state.unlock()
            guard chord.tests(event.flags) else {
                self.grab = nil
                swallowing = true
                return nil
            }
            let target = WindowMove.moved(grab.frame, from: grab.point, to: event.location)
            guard target.minX != grab.written.x || target.minY != grab.written.y else { return nil }
            grab.written = target.origin
            self.grab = grab
            AX.setOrigin(target.origin, of: grab.window)
            return nil

        case .leftMouseUp:
            if grab != nil {
                grab = nil
                return nil
            }
            if swallowing {
                swallowing = false
                return nil
            }
            return pass

        default:
            return pass
        }
    }
}
