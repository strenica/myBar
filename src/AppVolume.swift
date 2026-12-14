import AppKit
import CoreAudio

/// One application CoreAudio says can be heard, as a row would show it.
struct AudioApp: Equatable {
    /// What a level is saved under, so it survives the application quitting.
    let bundleID: String
    let pid: pid_t
    let name: String
    /// Whether it is producing sound right now.
    let playing: Bool

    static func == (left: AudioApp, right: AudioApp) -> Bool {
        left.bundleID == right.bundleID && left.pid == right.pid && left.playing == right.playing
    }
}

/// Per-application volume, as far as anything here can be pure.
///
/// macOS has no per-application volume: there is no property to set another process's gain, and the
/// only supported way to get its audio is a process tap (CoreAudio, macOS 14.2 on). A tap gives you
/// the samples and nothing else — measured on this machine, none of the 27 gain properties on the
/// tap, its aggregate device or their streams is settable — so the level is a multiplication in a
/// render callback. That is what `AppVolumeMixer` is, and this is the part of it the tests can reach.
enum AppVolume {
    /// A level, clamped to what a slider can say. A bundle with no saved level is at full volume.
    static func level(for bundle: String, in saved: [String: Double]) -> Double {
        min(1, max(0, saved[bundle] ?? 1))
    }

    /// Whether a level is worth keeping: full volume is the default, so saving it says nothing.
    static func worthSaving(_ level: Double) -> Bool {
        abs(level - 1) > 0.001
    }

    /// The applications that deserve a row.
    ///
    /// Anything making sound now, because that is the one you are reaching for, and anything still
    /// running that already has a level of its own, because otherwise a level set for a quiet
    /// application would be invisible until the moment it played. A bundle that has gone is dropped:
    /// its level stays saved, and comes back with the application.
    static func rows(running: [AudioApp], saved: [String: Double]) -> [AudioApp] {
        var seen = Set<String>()
        let ordered = running
            .filter { $0.playing || worthSaving(level(for: $0.bundleID, in: saved)) }
            .filter { seen.insert($0.bundleID).inserted }
            .sorted { left, right in
                if left.playing != right.playing { return left.playing }
                return left.name.localizedStandardCompare(right.name) == .orderedAscending
            }
        return ordered
    }

    /// What the callback does to one sample: the tapped application's audio, at its own level.
    ///
    /// `inout` because the mixer accumulates: several applications are summed into one output buffer,
    /// and the output starts at whatever the device already had there.
    static func add(_ sample: Float, at level: Double, to output: inout Float) {
        output += sample * Float(min(1, max(0, level)))
    }
}
