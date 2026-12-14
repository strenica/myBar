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

    private let ownPID = ProcessInfo.processInfo.processIdentifier
    /// Whether the rule is switched on. Read on the tap thread, written from the main thread.
    private var enabled = true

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

    /// Guards `saved`: this tap's own thread writes it, and the mover's tap reads it through
    /// `zoomByChord`.
    private let savedLock = NSLock()

    /// Frames to go back to on the second double-click, by window identity. `CFHash` of the AX
    /// window element, the same id the bar diffs on.
    private var saved: [UInt: SavedFrame] = [:]
    /// Where the frames are kept. Read from `SettingsFile` too: they are the one key in the domain
    /// that is not a setting, so an exported file neither carries nor replaces them.
    static let savedKey = "doubleClickFrames"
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

    override init() {
        super.init()
        loadSaved()
    }

    // MARK: the switch

    /// On or off, from the main thread. The tap itself belongs to `MouseTap`; a rule that is off just
    /// passes everything.
    func setEnabled(_ on: Bool) {
        state.lock()
        enabled = on
        state.unlock()
    }

    /// Whether the rule is on, so the tap that carries it can skip the work a press would otherwise
    /// cost when nothing is listening.
    var isOn: Bool {
        state.lock()
        defer { state.unlock() }
        return enabled
    }

    // MARK: the decision

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        state.lock()
        let enabled = self.enabled
        state.unlock()
        guard enabled else {
            swallowingUp = false
            return pass
        }

        switch type {
        case .leftMouseUp:
            if swallowingUp {
                swallowingUp = false
                return nil
            }
            return pass
        case .leftMouseDown:
            guard event.getIntegerValueField(.mouseEventClickState) == 2 else { return pass }
            // The display the click is on decides which bar the window is cut at; a click on a screen
            // with no bar of its own (the setting is off) is left to the application.
            guard let target = targetFrame(for: event.location) else { return pass }
            guard let probe = AX.hitTest(at: event.location) else { return pass }
            var pid: pid_t = 0
            AXUIElementGetPid(probe.window, &pid)
            // Never touch a window of our own. An AX write is carried out by the process that owns
            // the element, so for the settings window it ran AppKit's window code *here*, on the tap
            // thread, and trapped in the window-server transaction — the bar died mid-double-click.
            guard pid != ownPID else { return pass }
            guard Zoom.claims(probe.hit) else { return pass }
            // The remembered frames are shared with the mover's chord-held double-click, which runs
            // on another thread, so every look at `saved` happens under this lock.
            savedLock.lock()
            let took = zoom(probe: probe, target: target, pid: pid)
            savedLock.unlock()
            guard took else { return pass }
            swallowingUp = true
            return nil
        default:
            return pass
        }
    }

    /// The frame a zoom should produce for the bar on the display `point` is on, or nil when that
    /// display has no bar of its own.
    private func targetFrame(for point: CGPoint) -> CGRect? {
        state.lock()
        let regions = self.regions
        let top = self.mainMaxY
        state.unlock()
        guard let index = Zoom.display(containing: point, displays: regions.map(\.display),
                                       mainMaxY: top) else { return nil }
        return regions[index].target
    }

    /// The rule and the memory together: maximize, restore, hold, or leave the window to the
    /// application. The caller holds `savedLock`. Returns whether the click was taken.
    ///
    /// One implementation for both callers — this tap's title-bar double-click and the mover's
    /// chord-held one — because two copies of the remembered frames would drift, and the frame to put
    /// back is the whole feature.
    private func zoom(probe: (hit: ZoomHit, window: AXUIElement), target: CGRect, pid: pid_t) -> Bool {
        let key = UInt(CFHash(probe.window))
        // A window id outlives the window it was given to; a different process is a miss.
        if let entry = saved[key], entry.pid != pid { saved.removeValue(forKey: key) }
        let decision = Zoom.decide(current: probe.hit.window, target: target,
                                   hasSaved: saved[key] != nil)
        if decision == .pass {
            // Larger than the bar's frame: usually the application's own zoom, which it refuses
            // to resize — but a window that is merely larger than the strip does take the frame,
            // and leaving it there is the complaint that started this. Write the frame, and only
            // take the click if the window actually moved; otherwise the application gets it,
            // which is how its own zoom is undone.
            guard Zoom.isLargerThanTarget(probe.hit.window, target: target) else { return false }
            AX.setFrame(target, of: probe.window)
            guard let moved = AX.frame(of: probe.window),
                  Zoom.isMaximized(moved, target: target) else { return false }
            remember(probe.hit.window, key: key, pid: pid)
            return true
        }
        apply(decision, to: probe.window, current: probe.hit.window,
              target: target, key: key, pid: pid)
        return true
    }

    // MARK: for the mover

    /// A chord-held double-click on a window, asked for by `WindowMoveTap` when the pointer is not on a
    /// title bar: a title-bar double-click is already this tap's own, and the same click taken twice
    /// would zoom and then unzoom. Returns whether the click was taken.
    ///
    /// Called on the mover's tap thread, so it takes the memory lock itself.
    func zoomByChord(at point: CGPoint, probe: (hit: ZoomHit, window: AXUIElement), pid: pid_t) -> Bool {
        guard pid != 0, pid != ownPID else { return false }
        guard let target = targetFrame(for: point) else { return false }
        savedLock.lock()
        defer { savedLock.unlock() }
        return zoom(probe: probe, target: target, pid: pid)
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
        // At the cap the oldest frame goes rather than all of them: emptying the store made every
        // window the bar had maximized forget where it came from, so the next double-click had
        // nothing to put back and held instead.
        if saved.count >= 100, let oldest = saved.min(by: { $0.value.at < $1.value.at })?.key {
            saved.removeValue(forKey: oldest)
        }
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
