import AppKit
import ApplicationServices

/// Takes the title-bar double-click before an application can zoom its own window.
///
/// An active event tap is the only place a click can be stopped before it reaches the application,
/// and stopping it is the point: a window that has already zoomed refuses the frame it should have
/// (measured), while a window that never zoomed takes it. The tap runs on its own thread so the
/// Accessibility round trip that decides every double-click cannot wait behind the main thread.
final class ZoomTap: NSObject {
    /// Where a maximized window should end up, per display: a window is cut at the edge of the bar
    /// that lives on the display it is on. Written from the main thread when the bars are laid out,
    /// read from the tap thread.
    private let state = NSLock()
    private var regions: [(display: CGRect, target: CGRect)] = []
    /// The main display's top edge, to turn a click into Cocoa coordinates.
    private var mainMaxY: CGFloat = 0

    private var port: CFMachPort?
    private var thread: Thread?
    private var running = false
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    /// A frame a window had before myBar maximized it.
    ///
    /// Persisted, because the tap lives in this process: a rebuild or a login used to lose the way
    /// back, and the next double-click on a window myBar had maximized was handed to the
    /// application, which zoomed it over the bar. The pid and the age are stored alongside so a
    /// recycled window id is not mistaken for the window this frame came from.
    fileprivate struct SavedFrame {
        let pid: pid_t
        let frame: CGRect
        let at: Date
    }

    /// Frames to go back to on the second double-click, by window identity. `CFHash` of the AX
    /// window element, the same id the bar diffs on.
    private var saved: [UInt: SavedFrame] = [:]
    private static let savedKey = "doubleClickFrames"
    private static let savedLifetime: TimeInterval = 7 * 24 * 60 * 60
    /// The click that was swallowed has an up still coming; it goes with it.
    private var swallowingUp = false

    // MARK: geometry

    /// The strips are fixed for the session; a window zoomed by myBar stops at the top edge of the
    /// one on its own display. One entry per screen that has a bar.
    func update(regions: [(display: CGRect, target: CGRect)], mainMaxY: CGFloat) {
        state.lock()
        self.regions = regions
        self.mainMaxY = mainMaxY
        state.unlock()
    }

    // MARK: lifetime

    func start() {
        guard !running else { return }
        loadSaved()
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
            let regions = self.regions
            let top = self.mainMaxY
            state.unlock()
            // The display the click is on decides which bar the window is cut at; a click on a screen
            // with no bar of its own (the setting is off) is left to the application.
            guard let index = Zoom.display(containing: event.location,
                                           displays: regions.map(\.display),
                                           mainMaxY: top) else { return pass }
            let target = regions[index].target
            guard let probe = AX.hitTest(at: event.location) else { return pass }
            var pid: pid_t = 0
            AXUIElementGetPid(probe.window, &pid)
            // Never touch a window of our own. An AX write is carried out by the process that owns
            // the element, so for the settings window it ran AppKit's window code *here*, on the tap
            // thread, and trapped in the window-server transaction — the bar died mid-double-click.
            guard pid != ownPID else { return pass }
            guard Zoom.claims(probe.hit) else { return pass }
            let key = UInt(CFHash(probe.window))
            // A window id outlives the window it was given to; a different process is a miss.
            if let entry = saved[key], entry.pid != pid { saved.removeValue(forKey: key) }
            let decision = Zoom.decide(current: probe.hit.window, target: target,
                                       hasSaved: saved[key] != nil)
            if decision == .pass {
                // Larger than the bar's frame: usually the application's own zoom, which it refuses
                // to resize — but a window that is merely larger than the strip does take the frame,
                // and leaving it there is the complaint that started this. Write the frame, and only
                // swallow the click if the window actually moved; otherwise the application gets it,
                // which is how its own zoom is undone.
                guard Zoom.isLargerThanTarget(probe.hit.window, target: target) else { return pass }
                AX.setFrame(target, of: probe.window)
                guard let moved = AX.frame(of: probe.window),
                      Zoom.isMaximized(moved, target: target) else { return pass }
                swallowingUp = true
                remember(probe.hit.window, key: key, pid: pid)
                return nil
            }
            swallowingUp = true
            apply(decision, to: probe.window, current: probe.hit.window,
                  target: target, key: key, pid: pid)
            return nil
        default:
            return pass
        }
    }

    /// Maximize to the strip, or put back the frame the window had before myBar maximized it.
    private func apply(_ decision: Zoom.Decision, to window: AXUIElement,
                       current: CGRect, target: CGRect, key: UInt, pid: pid_t) {
        switch decision {
        case .maximize:
            remember(current, key: key, pid: pid)
            AX.setFrame(target, of: window)
        case .restore:
            guard let back = saved.removeValue(forKey: key) else { return }
            storeSaved()
            // The remembered frame can itself reach under the bar — it was the application's own zoom,
            // or a window last used before this display had a bar — and putting it back verbatim made
            // the second double-click look like it had ignored the limit.
            AX.setFrame(Zoom.restored(back.frame, limit: target), of: window)
        case .hold, .pass:
            return
        }
    }

    // MARK: remembering

    private func remember(_ frame: CGRect, key: UInt, pid: pid_t) {
        if saved.count > 100 { saved.removeAll() }
        saved[key] = SavedFrame(pid: pid, frame: frame, at: Date())
        storeSaved()
    }

    private func loadSaved() {
        guard let raw = UserDefaults.standard.dictionary(forKey: Self.savedKey) as? [String: [Double]]
        else { return }
        let now = Date()
        for (key, values) in raw {
            guard values.count == 6, let hash = UInt(key) else { continue }
            let at = Date(timeIntervalSince1970: values[5])
            guard now.timeIntervalSince(at) < Self.savedLifetime else { continue }
            saved[hash] = SavedFrame(
                pid: pid_t(values[0]),
                frame: CGRect(x: values[1], y: values[2], width: values[3], height: values[4]),
                at: at
            )
        }
    }

    /// Encoded and written off the tap thread: this runs on every double-click myBar takes, and the
    /// tap is where every click in every application waits. A serial queue keeps the writes in order.
    private static let storeQueue = DispatchQueue(label: "dev.mybar.savedFrames")

    /// Wait for a queued write to land — the frame a second double-click would restore was being lost
    /// when the bar quit straight after a maximize.
    static func flushSaved() {
        storeQueue.sync {}
    }

    private func storeSaved() {
        let snapshot = saved
        ZoomTap.storeQueue.async {
            var raw: [String: [Double]] = [:]
            for (key, entry) in snapshot {
                raw[String(key)] = [Double(entry.pid), entry.frame.minX, entry.frame.minY,
                                    entry.frame.width, entry.frame.height,
                                    entry.at.timeIntervalSince1970]
            }
            UserDefaults.standard.set(raw, forKey: ZoomTap.savedKey)
        }
    }
}

private let zoomTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<ZoomTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
