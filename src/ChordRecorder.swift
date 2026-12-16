import AppKit
import CoreGraphics

/// Reading a chord off the keyboard, for the settings page: press the combination you want and it is
/// that shortcut's.
///
/// A local monitor rather than a key view, because the chords worth having are the ones AppKit treats as
/// menu equivalents — ⌘E never reaches a view. A monitor runs before the window does, so the chord is
/// taken here instead of being performed.
final class ChordRecorder: ObservableObject {
    /// The entry waiting for a chord, so clicking another row moves the wait instead of starting a
    /// second one.
    @Published private(set) var waiting: UUID?

    /// The chord that was pressed. The page stores it and clears this.
    @Published var captured: Capture?

    struct Capture: Equatable {
        let entry: UUID
        let key: CGKeyCode
        /// `CGEventFlags` as its raw value, which is what the store holds.
        let modifiers: UInt64
    }

    private var monitor: Any?

    func toggle(_ entry: UUID) {
        waiting == entry ? stop() : start(entry)
    }

    func start(_ entry: UUID) {
        stop()
        waiting = entry
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, let entry = self.waiting else { return event }
            // Escape gives up: a control that listens for a key needs a way out that is not a key.
            if event.keyCode == 53 {
                self.stop()
                return nil
            }
            // A chord with no modifier is a letter taken from every application, so it is not on offer.
            // A bare modifier press arrives as `flagsChanged` and never reaches here.
            let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !held.isEmpty else { return nil }
            var flags: CGEventFlags = []
            if held.contains(.command) { flags.insert(.maskCommand) }
            if held.contains(.option) { flags.insert(.maskAlternate) }
            if held.contains(.control) { flags.insert(.maskControl) }
            if held.contains(.shift) { flags.insert(.maskShift) }
            self.captured = Capture(entry: entry, key: event.keyCode, modifiers: flags.rawValue)
            self.stop()
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        waiting = nil
    }

    deinit { stop() }
}
