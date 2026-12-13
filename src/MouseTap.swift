import ApplicationServices
import Foundation

/// The process's one session event tap, handing each mouse event to the rules that want it.
///
/// One tap, one thread, one re-enable path, and the order between the two rules written down in one
/// place — rather than two taps whose order against each other is whatever the window server decided.
/// The mover goes first (while its chord is held it claims the event, and it leaves a title-bar
/// click to the double-click rule), then the double-click rule. A rule that is switched off is a
/// rule that passes, not a tap that is torn down.
final class MouseTap: NSObject {
    let zoom: ZoomTap
    let move: WindowMoveTap

    /// Keys, handed on untouched. The tap is transport: it does not know what a key means, and the
    /// module that does — today the switcher — is not this object's business. Set before `start()`.
    var keyHandler: ((CGEventType, CGEvent) -> Unmanaged<CGEvent>?)?

    private var port: CFMachPort?
    private var thread: Thread?
    private var running = false

    init(zoom: ZoomTap = ZoomTap(), move: WindowMoveTap = WindowMoveTap()) {
        self.zoom = zoom
        self.move = move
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
        // Keys are in the mask because a module needs them before anything else does — ⌘⇥ has to be
        // taken before Dock.app sees it, and a session tap is the only place that can happen. What a
        // key means is `keyHandler`'s business, not the tap's.
        let mask = (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        // No tap without the Accessibility grant. Both rules then fall back: the application zooms
        // its own window over the bar, and a chord drag belongs to whatever the window's owner makes
        // of it. The settings page says where the grant lives.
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

        // Keys go to whoever asked for them, and to nothing else.
        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            guard let keyHandler else { return pass }
            return keyHandler(type, event)
        default:
            break
        }

        // The mover first: while its chord is held it decides everything, and it leaves the title bar
        // to the double-click rule rather than claiming the same click twice. What it passes on is
        // the event it was given, so the rule behind it sees the same click.
        guard move.handle(type: type, event: event) != nil else { return nil }
        return zoom.handle(type: type, event: event)
    }
}

private let mouseTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<MouseTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
