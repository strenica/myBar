import AppKit
import CoreAudio

/// One application, as a row in a mixer.
struct AudioApp: Equatable {
    /// What a level is saved under. An application's own identifier where it has one.
    let bundleID: String
    let name: String
    let icon: NSImage?
    /// Every process of this application that CoreAudio knows: an application's sound often comes
    /// from a helper, and one tap can cover the lot.
    let pids: [pid_t]
    /// Whether any of them is producing sound right now.
    let playing: Bool

    /// Rows are compared on what they draw; a rebuild of the list every two seconds must not repaint
    /// an unchanged one.
    static func == (left: AudioApp, right: AudioApp) -> Bool {
        left.bundleID == right.bundleID && left.name == right.name
            && left.pids == right.pids && left.playing == right.playing
    }
}

/// Per-application volume, as far as anything here can be pure.
///
/// macOS has no per-application volume: there is no property to set another process's gain, and the
/// only supported way to get its audio is a process tap (CoreAudio, macOS 14.2 on). A tap gives you
/// the samples and nothing else — measured on this machine, none of the 27 gain properties on the
/// tap, its aggregate device or their streams is settable — so the level is a multiplication in a
/// render callback. That is `AppVolumeMixer`, and this is the part the tests can reach.
enum AppVolume {
    /// A level, clamped to what a slider can say. A bundle with no saved level is at full volume.
    static func level(for bundle: String, in saved: [String: Double]) -> Double {
        min(1, max(0, saved[bundle] ?? 1))
    }

    /// Whether a level is worth keeping: full volume is the default, so saving it says nothing.
    static func worthSaving(_ level: Double) -> Bool {
        abs(level - 1) > 0.001
    }

    /// The rows of a mixer: every running application, the ones making a sound first, then the rest
    /// by name — and after those, anything that has a level of its own but is not running, so a level
    /// can still be seen and put back without waiting for the application to open.
    static func rows(running: [AudioApp], saved: [String: Double]) -> [AudioApp] {
        var seen = Set<String>()
        let live = running
            .filter { seen.insert($0.bundleID).inserted }
            .sorted { left, right in
                if left.playing != right.playing { return left.playing }
                return left.name.localizedStandardCompare(right.name) == .orderedAscending
            }
        return live
    }

    /// The applications that have a level but are not running, for the bottom of the page.
    static func asleep(running: [AudioApp], saved: [String: Double]) -> [(bundleID: String, level: Double)] {
        let live = Set(running.map(\.bundleID))
        return saved
            .filter { bundle, level in !live.contains(bundle) && worthSaving(level) }
            .map { (bundleID: $0.key, level: $0.value) }
            .sorted { $0.bundleID.localizedStandardCompare($1.bundleID) == .orderedAscending }
    }

    /// What the callback does to one sample: the tapped application's audio, at its own level.
    ///
    /// `inout` because the mixer accumulates: several applications are summed into one output buffer,
    /// and the output starts at whatever the device already had there.
    static func add(_ sample: Float, at level: Double, to output: inout Float) {
        output += sample * Float(min(1, max(0, level)))
    }
}
