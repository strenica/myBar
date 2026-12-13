import ApplicationServices
import Foundation

/// Which modifiers a drag has to be holding for it to move a window instead of doing whatever the
/// application does with a drag.
enum MoveChord: String, CaseIterable, Identifiable {
    /// The default. Shift is what keeps the chord out of the way: Option alone is a rectangular
    /// selection in Terminal and a duplicate in Figma, Illustrator and Photoshop, and a window
    /// mover that eats those is a window mover people turn off.
    case optionShift
    case option
    /// The chord macOS is most busy with: Command-drag moves a file instead of copying it in Finder,
    /// duplicates in Illustrator, and Command-Shift extends a selection in most text views. Offered
    /// because it is the most comfortable to hold, not because it is the safest — see the caption on
    /// the Modules page.
    case commandShift

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optionShift: return "Option + Shift"
        case .option: return "Option"
        case .commandShift: return "Command + Shift"
        }
    }

    var modifiers: CGEventFlags {
        switch self {
        case .optionShift: return [.maskAlternate, .maskShift]
        case .option: return [.maskAlternate]
        case .commandShift: return [.maskCommand, .maskShift]
        }
    }

    /// Every modifier the chord names is held.
    ///
    /// Extra bits are allowed on purpose: the flags carry device-dependent bits nothing sets by
    /// hand (`maskNonCoalesced`, the left/right device bits), so an exact match never held.
    func tests(_ flags: CGEventFlags) -> Bool {
        flags.intersection(modifiers) == modifiers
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
    /// Whether this mouse-down is taken from the application.
    ///
    /// `own` is the bar's own process id, and the check is the crash in `ZoomTap` again: an
    /// Accessibility write is carried out by the process that owns the element, so writing a frame
    /// to one of our own windows runs AppKit's window code on the tap thread and traps. The bar's
    /// panels are windows of this process, so a chord held over the bar stays with the bar.
    static func claims(flags: CGEventFlags, chord: MoveChord, reach: MoveReach,
                       hit: ZoomHit, pid: pid_t, own: pid_t) -> Bool {
        guard pid != 0, pid != own else { return false }
        guard chord.tests(flags) else { return false }
        guard hit.window.width > 0, hit.window.height > 0 else { return false }
        switch reach {
        case .content: return true
        case .titleBar: return Zoom.claims(hit)
        }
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

    private var port: CFMachPort?
    private var thread: Thread?
    private var running = false
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    /// The drag in progress. Only ever touched on the tap thread.
    private var grab: Grab?
    /// A drag whose chord was released partway through. The application never saw the down, so
    /// passing the rest of the gesture on would give it a drag with no beginning: it is swallowed
    /// until the pointer comes up.
    private var swallowing = false

    func update(chord: MoveChord, reach: MoveReach) {
        state.lock()
        self.chord = chord
        self.reach = reach
        state.unlock()
    }

    // MARK: lifetime

    func start() {
        guard !running else { return }
        running = true
        let thread = Thread { [weak self] in self?.run() }
        thread.name = "myBar window move tap"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
    }

    func stop() {
        guard running else { return }
        running = false
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        if let thread { perform(#selector(stopLoop), on: thread, with: nil as Any?, waitUntilDone: false) }
    }

    @objc private func stopLoop() {
        CFRunLoopStop(CFRunLoopGetCurrent())
    }

    private func run() {
        // A tap that was switched off partway through a drag leaves the grab behind, and every
        // later mouse-down would look like a drag already running. Cleared here, on the tap thread,
        // before this tap can be handed anything.
        grab = nil
        swallowing = false
        let mask = (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: windowMoveTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            // No tap without the Accessibility grant. The switch stays on and nothing moves: the
            // same trade the double-click makes, and the settings page says where the grant lives.
            running = false
            return
        }
        self.port = port
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        CFRunLoopRun()
    }

    // MARK: the gesture

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // A drag in flight ends with the tap. A grab left behind would make every later
            // mouse-down look like a drag already in progress and pass every one of them on.
            grab = nil
            swallowing = false
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return pass

        case .leftMouseDown:
            guard grab == nil else { return pass }
            state.lock()
            let chord = self.chord
            let reach = self.reach
            state.unlock()
            guard chord.tests(event.flags) else { return pass }
            // The hit test walks the application's tree — a web page nests dozens deep — so it
            // runs once per grab, and the frame it returns is what every later event is measured
            // from. Asking again for each pointer event would be one round trip per frame of drag.
            guard let probe = AX.hitTest(at: event.location) else { return pass }
            var pid: pid_t = 0
            AXUIElementGetPid(probe.window, &pid)
            guard WindowMove.claims(flags: event.flags, chord: chord, reach: reach,
                                    hit: probe.hit, pid: pid, own: ownPID) else { return pass }
            grab = Grab(window: probe.window, frame: probe.hit.window,
                        point: event.location, written: probe.hit.window.origin)
            // The down being swallowed is the click that would have brought this window forward,
            // so the raise has to happen here or a window in the background slides about behind
            // the one in front of it.
            AXUIElementPerformAction(probe.window, kAXRaiseAction as CFString)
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

private let windowMoveTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<WindowMoveTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
