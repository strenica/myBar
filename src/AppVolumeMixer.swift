import AppKit
import CoreAudio

/// Per-application volume: one process tap per application whose level is not 100 %, all carried by
/// one private aggregate device, and one render callback that scales each tap into the output.
///
/// Why it is shaped like this, measured on this machine (macOS 27.2.1, 2026-12-14):
/// - A tap is the only way to get one application's audio. `AudioHardwareCreateProcessTap` wants the
///   CoreAudio **process object**; a pid comes back `!obj` (560947818).
/// - Nothing on the chain has a settable gain: 27 combinations of device, stream, scope, element and
///   volume/level selector, none writable. So the level is a multiplication here.
/// - The tap arrives as one 2-channel interleaved 48 kHz input stream of the aggregate, and the
///   output is a buffer of the same shape (4096 B, 512 frames): 55 callbacks in 600 ms.
/// - A tap created with `.mutedWhenTapped` is the only copy of that application's sound, so if the
///   render callback does not run, that application is silent. Every failure path below therefore
///   tears the tap down again rather than leaving it muted; the callback is started before the tap
///   can be heard, and `stop()` puts the audio back.
final class AppVolumeMixer {
    /// The one mixer: the delegate builds and tears it down, and the volume page reports on it.
    static let shared = AppVolumeMixer()

    /// A level the mixer is not meant to touch. Anything at or above this is left alone entirely —
    /// not tapped, not muted, not touched.
    private static let untouched = 0.999

    private struct Tap {
        let pid: pid_t
        let bundleID: String
        let object: AudioObjectID
        let uid: String
    }

    private var taps: [Tap] = []
    private var device: AudioObjectID = 0
    private var proc: AudioDeviceIOProcID?
    /// The gains the callback reads, one per tap, in tap order. Written here, read there: a `Float`
    /// store is atomic on this architecture, and a callback that sees last poll's value for one
    /// buffer is a slider moving one frame late.
    private var gains: UnsafeMutablePointer<Float>?
    private var gainCount = 0

    /// Build the graph for whichever applications are below 100 %, and set the levels of the ones
    /// already tapped. Returns false when the graph could not be built and nothing is being changed.
    @discardableResult
    func apply(levels: [String: Double], apps: [AudioApp]) -> Bool {
        let wanted = apps.filter { $0.pid > 0 && AppVolume.level(for: $0.bundleID, in: levels) < Self.untouched }
        let wantedPids = Set(wanted.map(\.pid))
        if Set(taps.map(\.pid)) != wantedPids {
            return rebuild(for: wanted, levels: levels)
        }
        if gains == nil || gainCount != taps.count { return rebuild(for: wanted, levels: levels) }
        for (index, tap) in taps.enumerated() {
            gains?[index] = Float(AppVolume.level(for: tap.bundleID, in: levels))
        }
        return true
    }

    var isRunning: Bool { proc != nil }

    /// Why the last build refused, if it did: 0 when it worked. Nothing on screen can say this, and
    /// a refused build is silent, so it is kept where `--volume-probe` can read it.
    private(set) var failure: OSStatus = noErr
    private(set) var tapCount = 0

    /// The result of the last teardown. A graph that will not go away is worse than one that would
    /// not build: it holds the hardware and the application stays muted by a tap nobody is mixing.
    private(set) var teardown: OSStatus = noErr

    /// Take the whole graph away: the hardware hears every application again.
    func stop() {
        teardown = noErr
        if let proc, device != 0 { AudioDeviceStop(device, proc) }
        if let proc, device != 0 { AudioDeviceDestroyIOProcID(device, proc) }
        proc = nil
        if device != 0 {
            let status = AudioHardwareDestroyAggregateDevice(device)
            if status != noErr, teardown == noErr { teardown = status }
            device = 0
        }
        for tap in taps {
            if #available(macOS 14.2, *) {
                let status = AudioHardwareDestroyProcessTap(tap.object)
                if status != noErr, teardown == noErr { teardown = status }
            }
        }
        taps = []
        gains?.deallocate()
        gains = nil
        gainCount = 0
    }

    deinit { stop() }

    // MARK: the graph

    private func rebuild(for apps: [AudioApp], levels: [String: Double]) -> Bool {
        stop()
        failure = noErr
        guard !apps.isEmpty else { return true }
        guard #available(macOS 14.2, *) else { failure = -1; return false }
        guard let outputUID = Self.uid(of: Self.defaultOutput()) else { failure = -3; return false }

        // Taps first: a failure here means nothing is muted and nothing is heard differently.
        for app in apps {
            guard let processObject = Self.processObject(for: app.pid) else { continue }
            let description = CATapDescription(stereoMixdownOfProcesses: [processObject])
            // The tap replaces the application's own sound, so it is never heard twice — and only
            // once the callback below is running, which is why the device is started before this
            // is true of any tap.
            description.muteBehavior = .mutedWhenTapped
            description.name = "myBar \(app.name)"
            description.isPrivate = true
            var object: AudioObjectID = 0
            let tapStatus = AudioHardwareCreateProcessTap(description, &object)
            guard tapStatus == noErr, let tapUID = Self.tapUID(of: object) else {
                if object != 0 { AudioHardwareDestroyProcessTap(object) }
                if failure == noErr { failure = tapStatus == noErr ? -4 : tapStatus }
                continue
            }
            taps.append(Tap(pid: app.pid, bundleID: app.bundleID, object: object, uid: tapUID))
        }
        tapCount = taps.count
        guard !taps.isEmpty else { if failure == noErr { failure = -5 }; return false }

        let tapList: [[String: Any]] = taps.map {
            [kAudioSubTapUIDKey: $0.uid, kAudioSubTapDriftCompensationKey: 1]
        }

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "myBar Volume",
            kAudioAggregateDeviceUIDKey: "dev.mybar.volume.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: 1,
            kAudioAggregateDeviceIsStackedKey: 0,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: tapList
        ]
        var made: AudioObjectID = 0
        let aggregateStatus = AudioHardwareCreateAggregateDevice(description as CFDictionary, &made)
        guard aggregateStatus == noErr else {
            failure = aggregateStatus
            stop()
            return false
        }
        device = made

        // One gain per tap, in tap order, which is the order the aggregate's input streams come in.
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: taps.count)
        buffer.initialize(repeating: 1, count: taps.count)
        gains = buffer
        gainCount = taps.count
        for (index, tap) in taps.enumerated() {
            buffer[index] = Float(AppVolume.level(for: tap.bundleID, in: levels))
        }

        var identifier: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&identifier, made, nil) { [buffer, count = taps.count] _, input, _, output, _ in
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let outputs = UnsafeMutableAudioBufferListPointer(output)
            guard let first = outputs.first, let destination = first.mData else { return }
            memset(destination, 0, Int(first.mDataByteSize))
            // One input stream per tap, in the order they were described. Anything else is a shape
            // this does not understand, and silence is safer than the wrong gain on the wrong app.
            guard inputs.count == count else { return }
            for index in 0..<inputs.count {
                let source = inputs[index]
                guard let from = source.mData, source.mDataByteSize == first.mDataByteSize else { continue }
                let gain = buffer[index]
                let samples = UnsafeMutablePointer<Float>(OpaquePointer(destination))
                let input = UnsafePointer<Float>(OpaquePointer(from))
                let frames = Int(source.mDataByteSize) / MemoryLayout<Float>.size
                for frame in 0..<frames { samples[frame] += input[frame] * gain }
            }
        }
        guard status == noErr, let identifier else { failure = status; stop(); return false }
        proc = identifier
        let startStatus = AudioDeviceStart(device, identifier)
        guard startStatus == noErr else { failure = startStatus; stop(); return false }
        return true
    }

    /// Whether this bundle may capture an application's audio at all: one tap, made and taken away.
    ///
    /// The answer both the volume page and `--dump` want, because the failure this module has is
    /// silent — a refused tap is simply no sound changed, and no error on screen.
    static func tapAvailability() -> OSStatus {
        guard #available(macOS 14.2, *) else { return -1 }
        guard let quiet = audioApps().first(where: { !$0.playing }),
              let object = processObject(for: quiet.pid) else { return -2 }
        let description = CATapDescription(stereoMixdownOfProcesses: [object])
        description.muteBehavior = .unmuted          // nothing is silenced by asking
        description.name = "myBar availability"
        description.isPrivate = true
        var tap: AudioObjectID = 0
        let status = AudioHardwareCreateProcessTap(description, &tap)
        if status == noErr { AudioHardwareDestroyProcessTap(tap) }
        return status
    }

    // MARK: CoreAudio lookups

    private static func defaultOutput() -> AudioObjectID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device: AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return device
    }

    /// A tap's own uid, which is how it is named in an aggregate device.
    private static func tapUID(of object: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyUID,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value as String? : nil
    }

    /// A device's uid, which is how it is named in an aggregate device.
    private static func uid(of object: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value as String? : nil
    }

    /// The CoreAudio object for a process, which is what a tap description wants (not the pid).
    private static func processObject(for pid: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return nil }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr
        else { return nil }
        for object in objects {
            var pidAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID,
                                                        mScope: kAudioObjectPropertyScopeGlobal,
                                                        mElement: kAudioObjectPropertyElementMain)
            var value: pid_t = 0
            var valueSize = UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(object, &pidAddress, 0, nil, &valueSize, &value) == noErr else { continue }
            if value == pid { return object }
        }
        return nil
    }

    /// The applications CoreAudio knows about, with whether they are making sound and what they are
    /// called. No permission is needed for any of this.
    static func audioApps() -> [AudioApp] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr
        else { return [] }

        func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : 0
        }
        func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            var value: CFString?
            var size = UInt32(MemoryLayout<CFString?>.size)
            let status = withUnsafeMutablePointer(to: &value) {
                AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
            }
            return status == noErr ? value as String? : nil
        }

        var apps: [AudioApp] = []
        for object in objects {
            let pid = pid_t(bitPattern: number(object, kAudioProcessPropertyPID))
            guard pid > 0, pid != getpid() else { continue }
            let bundle = text(object, kAudioProcessPropertyBundleID) ?? ""
            guard !bundle.isEmpty else { continue }
            // A grid of helper processes is one application to the user: keep the one that is
            // playing, or the first seen.
            let playing = number(object, kAudioProcessPropertyIsRunningOutput) != 0
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName
                ?? bundle.split(separator: ".").last.map(String.init) ?? bundle
            if let index = apps.firstIndex(where: { $0.bundleID == bundle }) {
                if playing && !apps[index].playing {
                    apps[index] = AudioApp(bundleID: bundle, pid: pid, name: apps[index].name, playing: true)
                }
                continue
            }
            apps.append(AudioApp(bundleID: bundle, pid: pid, name: name, playing: playing))
        }
        return apps
    }
}

/// The applications the volume page draws, refreshed while that page is open.
///
/// A timer rather than the bar's poll: this is about what CoreAudio is doing, not about windows, and
/// the page is the only thing that reads it.
final class VolumeList: ObservableObject {
    static let shared = VolumeList()
    @Published private(set) var apps: [AudioApp] = []
    private var timer: Timer?

    func start() {
        refresh()
        guard timer == nil else { return }
        let ticker = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        ticker.tolerance = 0.5
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        let found = AppVolumeMixer.audioApps()
        if found != apps { apps = found }
    }
}
