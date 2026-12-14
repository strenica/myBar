import ApplicationServices
import Foundation

/// Resizes a window by right-dragging it, the edges it grabs decided by where the pointer went down.
///
/// Two things make this more than a copy of the mover with another button in it.
///
/// A right-button press is the one mouse gesture a window uses for something of its own — the
/// context menu — and there is no way to give the application a press it never saw. So the press is
/// swallowed, the drag is the resizer's, and a press that turns out to have no drag in it is handed
/// back as a real click when the button comes up. A context menu therefore opens on release instead
/// of on press; nothing else about it changes, and no application is left with a menu hanging.
///
/// And the application decides whether its window can be resized at all: a dialog, a palette, a
/// full-screen Space all refuse a size. That is asked once, at the press, before anything is
/// swallowed — so an application whose window will not resize keeps the gesture it always had.
final class ResizeTap: NSObject {
    /// What a drag is measured from, and what has been written so far.
    private struct Grab {
        let window: AXUIElement
        /// The window's frame when the button went down. Every later frame is computed from this.
        let frame: CGRect
        /// The pointer when the button went down, in the same coordinates as `frame`.
        let point: CGPoint
        /// Which edges the press grabbed.
        let zone: ResizeZone
        /// The last frame written, so an event that changes nothing does not repeat the round trip.
        var written: CGRect
    }

    /// Stamped on the click this tap hands back, so it is never read as a press to swallow.
    static let marker: Int64 = 0x6D_79_42_52_53  // "myBRS"

    /// How far the pointer has to travel before a right-button press is a drag rather than a click.
    ///
    /// A hand resting on a mouse moves a point or two between press and release. Without this every
    /// right-click on a resizable window would nudge the window and open no menu.
    static let threshold: CGFloat = 3

    /// Read on the tap thread, written from the main thread when a setting changes.
    private let state = NSLock()
    private var enabled = false

    private let ownPID = ProcessInfo.processInfo.processIdentifier

    /// The drag in progress. Only ever touched on the tap thread.
    private var grab: Grab?
    /// Whether the pointer has travelled far enough for this gesture to be a drag. Until it has,
    /// the press may still turn out to be a click and the window has not been touched.
    private var armed = false

    func update(enabled: Bool) {
        state.lock()
        self.enabled = enabled
        state.unlock()
    }

    /// Whether the module is on. The right button belongs to nothing else here, so this is the whole
    /// of whether a right-button press is worth looking at.
    var isOn: Bool {
        state.lock()
        defer { state.unlock() }
        return enabled
    }

    // MARK: the gesture

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        state.lock()
        let enabled = self.enabled
        state.unlock()
        guard enabled else {
            // A grab from before the switch went off would make the next press look like a drag
            // already in progress. Cleared here, on the thread that reads it.
            grab = nil
            armed = false
            return pass
        }

        switch type {
        case .rightMouseDown:
            guard grab == nil else { return pass }
            let clickState = event.getIntegerValueField(.mouseEventClickState)
            guard clickState != 2 else { return pass }
            guard let probe = AX.hitTest(at: event.location) else { return pass }
            var pid: pid_t = 0
            AXUIElementGetPid(probe.window, &pid)
            guard Resize.claims(hit: probe.hit, pid: pid, own: ownPID) else { return pass }
            // Asked before the press is swallowed: a window that will not take a size keeps its
            // right-click, its menu and whatever else it does with a right-drag.
            guard AX.canResize(probe.window) else { return pass }
            grab = Grab(window: probe.window, frame: probe.hit.window, point: event.location,
                        zone: Resize.zone(at: event.location, in: probe.hit.window),
                        written: probe.hit.window)
            armed = false
            return nil

        case .rightMouseDragged:
            guard var grab else { return pass }
            if !armed {
                let travel = hypot(event.location.x - grab.point.x, event.location.y - grab.point.y)
                guard travel > ResizeTap.threshold else { return nil }
                armed = true
            }
            let target = Resize.frame(grab.frame, from: grab.point, to: event.location, zone: grab.zone)
            guard target != grab.written else { return nil }
            let moved = target.origin != grab.written.origin
            let resized = target.size != grab.written.size
            grab.written = target
            self.grab = grab
            // Size first: the new position of a left or top edge only exists once the window has
            // been made big enough to hold it, and an application that clamps a size clamps it
            // around the origin it already has.
            if resized { AX.setSize(target.size, of: grab.window) }
            if moved { AX.setOrigin(target.origin, of: grab.window) }
            return nil

        case .rightMouseUp:
            guard grab != nil else { return pass }
            self.grab = nil
            let dragged = armed
            armed = false
            // A press with no drag in it was a click, and a click belongs to the application.
            if !dragged { handBack(at: event.location) }
            return nil

        default:
            return pass
        }
    }

    /// Posts the right-click this gesture swallowed, so a context menu still opens.
    ///
    /// Queued rather than posted here: a synthetic event posted from inside an event tap's callback
    /// can arrive back through that same callback before it has returned, with the gesture's state
    /// still being read. One turn later there is nothing to re-enter.
    ///
    /// The click carries `marker`, and `MouseTap` passes anything carrying it, so the click cannot
    /// be swallowed a second time by this rule.
    private func handBack(at point: CGPoint) {
        DispatchQueue.main.async {
            guard let source = CGEventSource(stateID: .hidSystemState) else { return }
            for type in [CGEventType.rightMouseDown, CGEventType.rightMouseUp] {
                guard let click = CGEvent(mouseEventSource: source, mouseType: type,
                                          mouseCursorPosition: point, mouseButton: .right)
                else { continue }
                click.setIntegerValueField(.eventSourceUserData, value: ResizeTap.marker)
                click.post(tap: .cghidEventTap)
            }
        }
    }
}
