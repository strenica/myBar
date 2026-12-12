import AppKit
import ApplicationServices

/// Takes the title-bar double-click before an application can zoom its own window.
///
/// An active event tap is the only place a click can be stopped before it reaches the application,
/// and stopping it is the point: a window that has already zoomed refuses the frame it should have
/// (measured), while a window that never zoomed takes it. The tap runs on its own thread so the
/// Accessibility round trip that decides every double-click cannot wait behind the main thread.
final class ZoomTap: NSObject {
    /// Where a maximized window should end up, and the display that frame belongs to. Written from
    /// the main thread when the bar is laid out, read from the tap thread.
    private let state = NSLock()
    private var target: CGRect?
    private var display: CGRect = .zero

    private var port: CFMachPort?
    private var thread: Thread?
    private var running = false

    /// Frames to go back to on the second double-click, by window identity. `CFHash` of the AX
    /// window element, the same id the bar diffs on, so it lives as long as the window does.
    private var saved: [UInt: CGRect] = [:]
    /// The click that was swallowed has an up still coming; it goes with it.
    private var swallowingUp = false

    // MARK: geometry

    /// The strip is fixed for the session; a window zoomed by myBar stops at its top edge.
    func update(display: CGRect, target: CGRect) {
        state.lock()
        self.display = display
        self.target = target
        state.unlock()
    }

    // MARK: lifetime

    func start() {
        guard !running else { return }
        running = true
        let thread = Thread { [weak self] in self?.run() }
        thread.name = "myBar double-click tap"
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
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: zoomTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            // No tap means myBar falls back to the old behaviour: the application zooms itself, its
            // window covers the bar, and the occlusion rule takes the bar off the screen.
            running = false
            return
        }
        self.port = port
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        CFRunLoopRun()
    }

    // MARK: the decision

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return pass
        case .leftMouseUp:
            if swallowingUp {
                swallowingUp = false
                return nil
            }
            return pass
        case .leftMouseDown:
            guard event.getIntegerValueField(.mouseEventClickState) == 2 else { return pass }
            state.lock()
            let display = self.display
            let target = self.target
            state.unlock()
            guard let target, display.contains(event.location) else { return pass }
            guard let probe = AX.hitTest(at: event.location) else { return pass }
            guard Zoom.claims(probe.hit) else { return pass }
            let key = UInt(CFHash(probe.window))
            let decision = Zoom.decide(current: probe.hit.window, target: target,
                                       hasSaved: saved[key] != nil)
            guard decision != .pass else { return pass }
            swallowingUp = true
            apply(decision, to: probe.window, current: probe.hit.window, target: target, key: key)
            return nil
        default:
            return pass
        }
    }

    /// Maximize to the strip, or put back the frame the window had before myBar maximized it.
    private func apply(_ decision: Zoom.Decision, to window: AXUIElement,
                       current: CGRect, target: CGRect, key: UInt) {
        switch decision {
        case .maximize:
            if saved.count > 200 { saved.removeAll() }
            saved[key] = current
            AX.setFrame(target, of: window)
        case .restore:
            guard let back = saved.removeValue(forKey: key) else { return }
            AX.setFrame(back, of: window)
        case .pass:
            return
        }
    }
}

private let zoomTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<ZoomTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
