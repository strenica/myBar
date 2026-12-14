import ApplicationServices
import Foundation

/// The process's one session event tap, handing each mouse event to the rules that want it.
///
/// One tap, one thread, one re-enable path, and the order between the rules written down in one
/// place — rather than three taps whose order against each other is whatever the window server
/// decided. The mover goes first (while its chord is held it claims the event, and it leaves a
/// title-bar click to the double-click rule), then the resizer (which is the right button, so it
/// never meets the mover), then the double-click rule. A rule that is switched off is a rule that
/// passes, not a tap that is torn down.
final class MouseTap: NSObject {
    let zoom: ZoomTap
    let move: WindowMoveTap
    let resize: ResizeTap

    private var port: CFMachPort?
    private var thread: Thread?
    private var running = false
    /// This process, for the one check that decides whether a press is the bar's own.
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    init(zoom: ZoomTap = ZoomTap(), move: WindowMoveTap = WindowMoveTap(),
         resize: ResizeTap = ResizeTap()) {
        self.zoom = zoom
        self.move = move
        self.resize = resize
        super.init()
        // The mover's chord-held double-click is the same rule, and the same remembered frames, as
        // the title-bar one. Wired here because this object owns both.
        move.zoomByChord = { [weak zoom] point, probe, pid in
            zoom?.zoomByChord(at: point, probe: probe, pid: pid) ?? false
        }
    }

    // MARK: lifetime

    func start() {
        guard !running else { return }
        running = true
        let thread = Thread { [weak self] in self?.run() }
        thread.name = "myBar mouse tap"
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
        // The mask is fixed when the tap is made, so it names every event a rule could want and the
        // switch that decides whether a rule reads one is the rule's own. The right button is in
        // here for the resizer, which is off by default: a rule that is off costs one comparison per
        // event, and a tap rebuilt on every switch is a tap that can be refused on the rebuild.
        let mask = (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.rightMouseDragged.rawValue)
            | (1 << CGEventType.rightMouseUp.rawValue)
        // No tap without the Accessibility grant. Every rule then falls back: the application zooms
        // its own window over the bar, a chord drag belongs to whatever the window's owner makes of
        // it, and a right-drag is the application's. The settings page says where the grant lives.
        // The session level, for the mouse. Keys live in `KeyTap`, which has to sit at the HID level
        // to be ahead of the system's hotkeys — a different level, so a different tap.
        guard let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: mouseTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            running = false
            return
        }
        port = created
        guard let port else { return }
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        CFRunLoopRun()
    }

    // MARK: the dispatch

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        // macOS disables a tap that times out, and the notification is the tap's own business.
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return pass
        default:
            break
        }

        // A right-click the resizer handed back to the application is not one to claim again: the
        // click carries a marker that says so.
        if event.getIntegerValueField(.eventSourceUserData) == ResizeTap.marker { return pass }

        // A press on one of our own windows belongs to the bar. Decided here, before any rule, and
        // decided by the window server rather than by Accessibility: the element under the pointer
        // would be a SwiftUI view of this process, so the query is answered *in* this process, by
        // `NSHostingView.accessibilityHitTest`, which syncs the main thread before it answers.
        // Measured, that deadlocks the bar — the tap thread waiting for the main thread, and the main
        // thread, inside an Accessibility read of its own, waiting for the tap thread's call to
        // return. One `CGWindowListCopyWindowInfo` (115 µs here) answers whose window the point is
        // over without entering any process at all, and every rule's own `pid != own` check stays as
        // a second line of defence.
        //
        // Asked only for a press a rule could want, so an ordinary click in an ordinary application
        // still costs nothing: the right button when the resizer is on, the chord when it is held, and
        // the second click of a pair when the double-click rule is.
        let claimed = (type == .rightMouseDown && resize.wants(event.flags))
            || (type == .leftMouseDown
                && (move.wants(event.flags)
                    || (zoom.isOn && event.getIntegerValueField(.mouseEventClickState) == 2)))
        if claimed, isOwnWindow(at: event.location) { return pass }

        // The mover first: while its chord is held it decides everything, and it leaves the title bar
        // to the double-click rule rather than claiming the same click twice. What it passes on is
        // the event it was given, so the rule behind it sees the same click.
        guard move.handle(type: type, event: event) != nil else { return nil }
        guard resize.handle(type: type, event: event) != nil else { return nil }
        return zoom.handle(type: type, event: event)
    }

    /// Whether the topmost window at a point is one of this application's.
    ///
    /// The list is front to back, so the first window holding the point is the one the event would
    /// have gone to, and the only owner that matters.
    private func isOwnWindow(at point: CGPoint) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return false }
        for window in windows {
            guard let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let box = CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0,
                             width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
            guard box.contains(point) else { continue }
            return (window[kCGWindowOwnerPID as String] as? pid_t) == ownPID
        }
        return false
    }
}

private let mouseTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<MouseTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
