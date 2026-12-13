import ApplicationServices
import Foundation

/// The tap that takes keys — at the HID level, which is the only level ahead of the system's hotkeys.
///
/// ⌘⇥ is a symbolic hotkey: by the time a *session* tap sees it, Dock.app has already opened its
/// switcher. Measured, with a session tap: both panels on screen at once. The HID level is upstream of
/// that, so a module that wants to own a system shortcut has to live here.
///
/// The price is that this tap is upstream of every synthetic event too — an event posted with
/// `CGEvent.post(tap: .cghidEventTap)` never reaches a HID tap, and one posted at the session tap does
/// not either. So this part cannot be tested by posting keys; the test is a real ⌘⇥.
final class KeyTap: NSObject {
    /// What a key means. Set before `start()`; called on the tap thread.
    var handler: ((CGEventType, CGEvent) -> Unmanaged<CGEvent>?)?

    private var port: CFMachPort?
    private var thread: Thread?
    private var running = false

    func start() {
        guard !running else { return }
        running = true
        let thread = Thread { [weak self] in self?.run() }
        thread.name = "myBar key tap"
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
        let mask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        // No tap without the Accessibility grant. Then ⌘⇥ stays the Dock's and nothing is swallowed:
        // the module degrades to "not installed" rather than to a broken keyboard.
        // The session level. It used to be the HID level, to be ahead of the system's ⌘⇥ hotkey — but
        // no tap is ahead of that one (measured both levels), and the binding is switched off instead
        // (`SystemHotKey`). At the session level a synthetic key still reaches the tap, so this half of
        // the switcher can be measured.
        guard let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: keyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            running = false
            return
        }
        port = created
        let source = CFMachPortCreateRunLoopSource(nil, created, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        CFRunLoopRun()
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        // macOS switches a tap off that times out, and that notification is the tap's own business.
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return pass
        default:
            break
        }
        guard let handler else { return pass }
        return handler(type, event)
    }
}

private let keyTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<KeyTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
