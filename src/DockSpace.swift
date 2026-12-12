import AppKit

/// Borrows the strip of screen macOS reserves for the Dock, so that zoomed windows stop at the
/// bar instead of sliding underneath it.
///
/// There is no API for a third-party app to reserve screen space: `NSScreen.visibleFrame` is
/// whatever the Dock and the menu bar leave behind, and apps lay themselves out against it. So
/// myBar temporarily becomes the Dock — same place, right height, drawn over it — and hands the
/// user's own Dock settings back when it stops or quits.
final class DockSpace {
    static let shared = DockSpace()

    private enum Key {
        static let saved = "dockSettingsSaved"
        static let autohide = "dockSavedAutohide"
        static let tilesize = "dockSavedTilesize"
    }

    /// Height the Dock adds around its tiles. Measured on macOS 26: 16→36, 22→42, 28→48.
    static let chromeHeight: CGFloat = 20

    /// 16 is the smallest tile size the Dock accepts.
    private static let minimumTilesize = 16

    private static func sameDisplay(_ a: NSScreen, _ b: NSScreen) -> Bool {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let idA = (a.deviceDescription[key] as? NSNumber)?.uint32Value
        let idB = (b.deviceDescription[key] as? NSNumber)?.uint32Value
        return idA != nil && idA == idB
    }

    private let defaults = UserDefaults.standard
    private(set) var isSquatting = false
    /// The tile size the current squat was granted for, so the Dock can be put back exactly as
    /// the squat needs it without measuring again.
    private(set) var squatTilesize = 0

    /// Whether the user's own Dock hides itself. If it does not, handing the strip back would put
    /// a row of Dock icons along the bottom of whatever is fullscreen, so it is not handed back.
    var savedAutohide: Bool { defaults.bool(forKey: Key.autohide) }

    /// Points macOS currently leaves free at the bottom of `screen`.
    static func reservedStrip(on screen: NSScreen?) -> CGFloat {
        guard let screen else { return 0 }
        return max(0, screen.visibleFrame.minY - screen.frame.minY)
    }

    /// The strip on the display the Dock is on, which is the only one that can ever be borrowed.
    static var reservedStrip: CGFloat {
        reservedStrip(on: dockScreen() ?? NSScreen.main)
    }

    /// The display the Dock lives on: the main display, the one with the menu bar. macOS keeps the
    /// Dock at the bottom of that display and reserves space there and nowhere else, so a bar on
    /// another display has nothing to borrow.
    static func dockScreen() -> NSScreen? {
        NSScreen.screens.first
    }

    /// Claims the strip for a bar of `barHeight`, then reports the height actually granted —
    /// the Dock's own rounding wins over the request, and the bar should fill what it got.
    ///
    /// A bar on any other display gets nothing and leaves the Dock alone: borrowing is only
    /// possible where the Dock is, so restarting it for a display it does not cover would be
    /// pointless.
    func apply(barHeight: CGFloat, on screen: NSScreen?, completion: @escaping (CGFloat) -> Void) {
        guard let screen, let dockScreen = Self.dockScreen(),
              Self.sameDisplay(screen, dockScreen) else {
            completion(Self.reservedStrip(on: screen))
            return
        }
        saveOriginalSettings()

        let tilesize = max(Self.minimumTilesize, Int((barHeight - Self.chromeHeight).rounded()))
        isSquatting = true
        squatTilesize = tilesize
        let expected = CGFloat(tilesize) + Self.chromeHeight
        setDockPreferences(autohide: false, tilesize: tilesize, expectedStrip: expected,
                           cycles: 2) { [weak self] in
            guard let self else { return }
            // Report what macOS actually granted: the Dock's own rounding wins over the request.
            self.waitForStrip(expected: expected, attempts: 12) { _ in completion(Self.reservedStrip) }
        }
    }

    /// Puts the user's Dock settings back, exactly as they were before the first apply().
    ///
    /// Reports as soon as a Dock with those settings is up, because the caller is waiting to stop
    /// covering the bottom of the screen. A strip macOS still holds at that moment is chased down
    /// in the background: that is the documented wedge, one more cycle clears it, and by then
    /// nothing on screen is going to flash.
    func restore(completion: (() -> Void)? = nil) {
        guard defaults.bool(forKey: Key.saved) else {
            completion?()
            return
        }
        let autohide = defaults.bool(forKey: Key.autohide)
        let tilesize = defaults.integer(forKey: Key.tilesize)
        let expectedStrip: CGFloat = autohide ? 0 : CGFloat(tilesize) + Self.chromeHeight
        defaults.removeObject(forKey: Key.saved)
        isSquatting = false

        setDockPreferences(autohide: autohide, tilesize: tilesize,
                           expectedStrip: expectedStrip, cycles: 1) { [weak self] in
            completion?()
            guard let self, abs(Self.reservedStrip - expectedStrip) >= 0.5 else { return }
            self.setDockPreferences(autohide: autohide, tilesize: tilesize,
                                    expectedStrip: expectedStrip, cycles: 1, completion: {})
        }
    }

    /// Takes the Dock off the screen, or puts it back behind the bar, without touching the strip
    /// or the saved baseline.
    ///
    /// This is what a fullscreen window needs. The strip itself is not the problem — macOS keeps
    /// reserving it long after the Dock stops drawing (measured: `autohide = 1` and still 40 pt
    /// reserved after two restarts) — the row of Dock icons along the bottom of the screen is. So
    /// the Dock is simply told to hide itself, and it does that within one Dock restart, with no
    /// need to wait for a strip to appear or disappear.
    func setDockHidden(_ hidden: Bool) {
        writeDockPreference("autohide", flag: hidden)
        if squatTilesize > 0 { writeDockPreference("tilesize", int: squatTilesize) }
        killDock()
    }

    /// Blocking restore for application shutdown: the async path can be cut short when the
    /// process exits, leaving macOS holding a strip myBar no longer needs.
    func restoreSynchronously() {
        guard defaults.bool(forKey: Key.saved) else { return }
        let autohide = defaults.bool(forKey: Key.autohide)
        let tilesize = defaults.integer(forKey: Key.tilesize)
        let expected: CGFloat = autohide ? 0 : CGFloat(tilesize) + Self.chromeHeight

        for _ in 0..<2 where abs(Self.reservedStrip - expected) >= 0.5 {
            killDock()
            Thread.sleep(forTimeInterval: 0.9)
            writeDockPreference("autohide", flag: autohide)
            writeDockPreference("tilesize", int: tilesize)
            Thread.sleep(forTimeInterval: 0.2)
            killDock()
            Thread.sleep(forTimeInterval: 1.6)
        }
        defaults.removeObject(forKey: Key.saved)
        isSquatting = false
    }

    // MARK: - Dock preferences

    /// A running Dock keeps the settings it started with, so the preference write has to happen
    /// while no Dock is alive: kill, write, kill. One kill is not enough — the fresh Dock can
    /// still come up with the state the old one left behind — hence the verification pass and the
    /// second cycle.
    ///
    /// The kills are graceful (SIGTERM). SIGKILL was tried and is worse: killing the Dock
    /// repeatedly leaves its live state diverged from com.apple.dock, with macOS still reserving
    /// a strip the preferences say is gone, and only a toggle in System Settings resyncs it.
    private func setDockPreferences(autohide: Bool,
                                    tilesize: Int,
                                    expectedStrip: CGFloat,
                                    cycles: Int,
                                    cycle: Int = 0,
                                    completion: @escaping () -> Void) {
        killDock()
        after(0.9) {
            self.writeDockPreference("autohide", flag: autohide)
            self.writeDockPreference("tilesize", int: tilesize)
            self.after(0.2) {
                self.killDock()
                // The fresh Dock needs a moment to lay out, and how long varies. Polling instead
                // of checking once at a fixed delay keeps a slow start from looking like a
                // failure and buying a second kill cycle for nothing.
                self.waitForStrip(expected: expectedStrip, attempts: 10) { settled in
                    if settled || cycle + 1 >= cycles {
                        completion()
                    } else {
                        self.setDockPreferences(autohide: autohide,
                                                tilesize: tilesize,
                                                expectedStrip: expectedStrip,
                                                cycles: cycles,
                                                cycle: cycle + 1,
                                                completion: completion)
                    }
                }
            }
        }
    }

    private func saveOriginalSettings() {
        guard !defaults.bool(forKey: Key.saved) else { return }
        defaults.set(readDockPreference("autohide") == "1", forKey: Key.autohide)
        defaults.set(Int(readDockPreference("tilesize")) ?? 48, forKey: Key.tilesize)
        defaults.set(true, forKey: Key.saved)
    }

    /// The Dock restarts asynchronously, so the granted strip is polled, not computed. Reports
    /// whether the strip it was asked for is the one macOS is now leaving.
    private func waitForStrip(expected: CGFloat,
                              attempts: Int,
                              attempt: Int = 0,
                              completion: @escaping (Bool) -> Void) {
        let settled = abs(Self.reservedStrip - expected) < 0.5
        if settled || attempt >= attempts {
            completion(settled)
            return
        }
        after(0.25) { [weak self] in
            self?.waitForStrip(expected: expected,
                               attempts: attempts,
                               attempt: attempt + 1,
                               completion: completion)
        }
    }

    private func after(_ seconds: TimeInterval, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func readDockPreference(_ key: String) -> String {
        run("/usr/bin/defaults", ["read", "com.apple.dock", key])
    }

    private func writeDockPreference(_ key: String, flag: Bool) {
        run("/usr/bin/defaults", ["write", "com.apple.dock", key, "-bool", flag ? "true" : "false"])
    }

    private func writeDockPreference(_ key: String, int: Int) {
        run("/usr/bin/defaults", ["write", "com.apple.dock", key, "-int", "\(int)"])
    }

    private func killDock() {
        run("/usr/bin/killall", ["Dock"])
    }

    @discardableResult
    private func run(_ path: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return ""
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
