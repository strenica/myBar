import AppKit
import CoreAudio
import SwiftUI

/// The system output volume: the lane at the top of a mixer.
///
/// A device may offer one volume for the whole device or one per channel — the AirPods here offer
/// the channels only, which is why reading the main element alone answered nothing.
enum SystemVolume {
    /// 0…1, or nil when the device offers no volume at all (some USB and virtual devices do not).
    static func level() -> Double? {
        guard let device = outputDevice() else { return nil }
        if let whole = read(device, element: kAudioObjectPropertyElementMain) { return Double(whole) }
        let channels = [read(device, element: 1), read(device, element: 2)].compactMap { $0 }
        guard !channels.isEmpty else { return nil }
        return Double(channels.reduce(0, +) / Float32(channels.count))
    }

    static func set(_ level: Double) {
        guard let device = outputDevice() else { return }
        let value = Float32(min(1, max(0, level)))
        if write(device, element: kAudioObjectPropertyElementMain, value) { return }
        _ = write(device, element: 1, value)
        _ = write(device, element: 2, value)
    }

    static func outputDevice() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device: AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return device
    }

    private static func read(_ device: AudioObjectID, element: UInt32) -> Float32? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                 mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: element)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func write(_ device: AudioObjectID, element: UInt32, _ value: Float32) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                 mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: element)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue
        else { return false }
        var level = value
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &level) == noErr
    }
}

/// The output lane's value, as the slider should see it.
///
/// A slider bound straight to the device reads it — a CoreAudio call — on every frame it draws, and
/// lets the device answer for where the thumb is. Measured on the AirPods here, the device is instant
/// and exact (set 0.4732, read 0.4732), so the stutter was never the device: it was the read on the
/// drawing path. This holds the value the user is dragging to, publishes it immediately, and writes to
/// the device behind it, coalesced, so a drag sends a handful of writes instead of one per pixel.
final class SystemVolumeModel: ObservableObject {
    static let shared = SystemVolumeModel()

    /// What the slider shows. The source of truth while a drag is in progress.
    @Published var level: Double = SystemVolume.level() ?? 1
    /// Set by the slider while the user is holding it: the device is not allowed to answer then.
    var isEditing = false

    private var pending: DispatchWorkItem?

    /// A binding whose thumb moves with the drag, not with the device.
    var binding: Binding<Double> {
        Binding(get: { self.level }, set: { self.set($0) })
    }

    /// What the slider tells us when the thumb is picked up and let go.
    func editing(_ isEditing: Bool) {
        self.isEditing = isEditing
        if isEditing { pending?.cancel() } else { SystemVolume.set(level) }
    }

    func set(_ value: Double) {
        let clamped = min(1, max(0, value))
        guard clamped != level else { return }
        level = clamped
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            SystemVolume.set(self.level)
        }
        pending = work
        // 40 ms is under a frame at 60 Hz and well under the gap between two drag events, so the
        // device follows the drag without being written once per pixel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: work)
    }

    /// Adopt what the device says — the keyboard's volume keys, Control Centre, another app — as long
    /// as the user is not dragging: the drag is the newer truth.
    func refresh() {
        guard !isEditing, let current = SystemVolume.level(), abs(current - level) > 0.002 else { return }
        level = current
    }
}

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
///   tears the tap down again rather than leaving it muted, and `stop()` puts the audio back.
final class AppVolumeMixer {
    /// The one mixer: the delegate builds and tears it down, and the volume page reports on it.
    static let shared = AppVolumeMixer()

    /// A level the mixer is not meant to touch. Anything at or above this is left alone entirely —
    /// not tapped, not muted, not touched.
    private static let untouched = 0.999

    private struct Tap {
        /// The row this tap belongs to: one tap per application, covering every one of its processes.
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

    /// Why the last build refused, if it did: 0 when it worked. Nothing on screen can say this, and
    /// a refused build is silent, so it is kept where `--volume-probe` and the page can read it.
    private(set) var failure: OSStatus = noErr
    private(set) var tapCount = 0

    /// The result of the last teardown. A graph that will not go away is worse than one that would
    /// not build: it holds the hardware and the application stays muted by a tap nobody is mixing.
    private(set) var teardown: OSStatus = noErr

    var isRunning: Bool { proc != nil }

    /// Build the graph for whichever applications are below 100 %, and set the levels of the ones
    /// already tapped. Returns false when the graph could not be built and nothing is being changed.
    @discardableResult
    func apply(levels: [String: Double], apps: [AudioApp]) -> Bool {
        let wanted = apps.filter { !$0.pids.isEmpty && AppVolume.level(for: $0.bundleID, in: levels) < Self.untouched }
        guard gains != nil, Set(taps.map(\.bundleID)) == Set(wanted.map(\.bundleID)) else {
            return rebuild(for: wanted, levels: levels)
        }
        for (index, tap) in taps.enumerated() {
            gains?[index] = Float(AppVolume.level(for: tap.bundleID, in: levels))
        }
        return true
    }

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
        tapCount = 0
    }

    deinit { stop() }

    // MARK: the graph

    private func rebuild(for apps: [AudioApp], levels: [String: Double]) -> Bool {
        stop()
        failure = noErr
        guard !apps.isEmpty else { return true }
        guard #available(macOS 14.2, *) else { failure = -1; return false }
        guard let outputUID = Self.uid(of: SystemVolume.outputDevice()) else { failure = -3; return false }

        // Taps first: a failure here means nothing is muted and nothing is heard differently.
        for app in apps {
            // Every process of the application at once: a browser plays from a helper, and one tap
            // covers the application and its helpers together.
            let objects = app.pids.compactMap { Self.processObject(for: $0) }
            guard !objects.isEmpty else { continue }
            let description = CATapDescription(stereoMixdownOfProcesses: objects)
            // The tap replaces the application's own sound, so it is never heard twice — and only
            // once the callback below is running, which is why the device is started before this is
            // true of any tap.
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
            taps.append(Tap(bundleID: app.bundleID, object: object, uid: tapUID))
        }
        tapCount = taps.count
        guard !taps.isEmpty else { if failure == noErr { failure = -5 }; return false }

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "myBar Volume",
            kAudioAggregateDeviceUIDKey: "dev.mybar.volume.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: 1,
            kAudioAggregateDeviceIsStackedKey: 0,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: taps.map {
                [kAudioSubTapUIDKey: $0.uid, kAudioSubTapDriftCompensationKey: 1]
            }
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
        guard let quiet = apps().first(where: { !$0.playing && $0.pids.contains(where: { processObject(for: $0) != nil }) }),
              let object = quiet.pids.lazy.compactMap({ processObject(for: $0) }).first else { return -2 }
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

    private static func uid(of object: AudioObjectID?) -> String? {
        guard let object else { return nil }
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

    /// The CoreAudio object for a process, which is what a tap description wants (not the pid).
    private static func processObject(for pid: pid_t) -> AudioObjectID? {
        guard let processes = processObjects() else { return nil }
        for (object, processPID) in processes where processPID == pid { return object }
        return nil
    }

    /// Every process object CoreAudio knows, with its pid.
    private static func processObjects() -> [(AudioObjectID, pid_t)]? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return nil }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr
        else { return nil }

        var found: [(AudioObjectID, pid_t)] = []
        for object in objects {
            var pidAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID,
                                                        mScope: kAudioObjectPropertyScopeGlobal,
                                                        mElement: kAudioObjectPropertyElementMain)
            var value: pid_t = 0
            var valueSize = UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(object, &pidAddress, 0, nil, &valueSize, &value) == noErr else { continue }
            found.append((object, value))
        }
        return found
    }

    // MARK: the rows

    /// Every running application, with what CoreAudio knows about its sound.
    ///
    /// The rows are applications, not processes: a browser plays from a helper, and "Helium 40 %" is
    /// what a mixer should say. A process no application claims — a WebKit audio process has no
    /// regular application of its own — becomes its own row rather than being dropped, because a row
    /// that is missing is an application nobody can turn down.
    static func apps() -> [AudioApp] {
        let processes = audioProcesses()
        var apps: [AudioApp] = []
        var claimed = Set<pid_t>()

        for application in NSWorkspace.shared.runningApplications
        where application.activationPolicy == .regular && application.processIdentifier > 0 {
            guard let bundle = application.bundleIdentifier, !bundle.isEmpty else { continue }
            let mine = processes.filter { $0.bundle == bundle || $0.bundle.hasPrefix(bundle + ".") }
            claimed.formUnion(mine.map(\.pid))
            apps.append(AudioApp(bundleID: bundle,
                                 name: application.localizedName ?? bundle,
                                 icon: application.icon,
                                 pids: mine.map(\.pid),
                                 playing: mine.contains { $0.playing }))
        }

        for process in processes where process.playing && !claimed.contains(process.pid) {
            let name = NSRunningApplication(processIdentifier: process.pid)?.localizedName
                ?? (process.bundle.split(separator: ".").last.map(String.init) ?? process.bundle)
            apps.append(AudioApp(bundleID: process.bundle, name: name, icon: nil,
                                 pids: [process.pid], playing: true))
        }
        return apps
    }

    private struct AudioProcess {
        let pid: pid_t
        let bundle: String
        let playing: Bool
    }

    /// Every process CoreAudio is carrying audio for, with its bundle and whether it is producing.
    private static func audioProcesses() -> [AudioProcess] {
        guard let objects = processObjects() else { return [] }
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

        var found: [AudioProcess] = []
        for (object, pid) in objects {
            guard pid > 0, pid != getpid() else { continue }
            guard let bundle = text(object, kAudioProcessPropertyBundleID), !bundle.isEmpty else { continue }
            found.append(AudioProcess(pid: pid, bundle: bundle,
                                      playing: number(object, kAudioProcessPropertyIsRunningOutput) != 0))
        }
        return found
    }
}

/// The applications the mixer draws, refreshed while something is showing them.
///
/// A timer rather than the bar's poll: this is about what CoreAudio is doing, not about windows.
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
        let found = AppVolumeMixer.apps()
        if found != apps { apps = found }
        // The output lane follows the keyboard's volume keys too, when nothing is being dragged.
        SystemVolumeModel.shared.refresh()
    }
}
