import AppKit
import CoreAudio
import SwiftUI

/// The mixer as one view, used by the menu-bar item — the Windows mixer's list, in this system's
/// materials: the output device and its level at the top, one row per application below it, each
/// with its own icon, its own slider and its own number.
struct MixerList: View {
    @ObservedObject var settings = Settings.shared
    @ObservedObject var volume = VolumeList.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            deviceRow
            Divider().padding(.horizontal, 12)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(AppVolume.rows(running: volume.apps, saved: settings.appVolumeLevels),
                            id: \.bundleID) { app in
                        appRow(app)
                    }
                    if volume.apps.isEmpty {
                        Text("Nothing is open.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 340)
        }
        .frame(width: 320)
    }

    /// The device lane: what sound is going to, and the system volume for all of it.
    private var deviceRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "hifispeaker.fill")
                .font(.system(size: 15))
                .frame(width: 22)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(deviceName).font(.system(size: 12, weight: .medium))
                Text("Output").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            SystemSlider().frame(width: 110)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func appRow(_ app: AudioApp) -> some View {
        HStack(spacing: 10) {
            Group {
                if let icon = app.icon {
                    Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "app.dashed").resizable().aspectRatio(contentMode: .fit)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(.system(size: 12)).lineLimit(1)
                if !app.playing {
                    Text("not playing").font(.system(size: 9)).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 6)
            Slider(value: level(app.bundleID), in: 0...1)
                .frame(width: 110)
            Text("\(Int((AppVolume.level(for: app.bundleID, in: settings.appVolumeLevels) * 100).rounded()))")
                .font(.system(size: 11, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 24, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
        .opacity(app.playing ? 1 : 0.75)
    }

    private var deviceName: String {
        guard let device = SystemVolume.outputDevice() else { return "Output" }
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        _ = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
        }
        return value as String? ?? "Output"
    }

    private func level(_ bundle: String) -> Binding<Double> {
        Binding(
            get: { AppVolume.level(for: bundle, in: settings.appVolumeLevels) },
            set: { new in
                if AppVolume.worthSaving(new) {
                    settings.appVolumeLevels[bundle] = new
                } else {
                    settings.appVolumeLevels.removeValue(forKey: bundle)
                }
            }
        )
    }
}

/// The system output level as a slider, read from and written to the device itself.
private struct SystemSlider: View {
    var body: some View {
        Slider(value: Binding(
            get: { SystemVolume.level() ?? 1 },
            set: { SystemVolume.set($0) }
        ), in: 0...1)
    }
}

/// The menu-bar speaker, and the popover it opens. A module of its own, because a menu bar item is
/// something the user switched on, not something the app puts there.
final class VolumeItem: NSObject {
    private var item: NSStatusItem?
    private var popover: NSPopover?

    var isShown: Bool { item != nil }

    func show() {
        guard item == nil else { return }
        let bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        bar.button?.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Volume")
        bar.button?.image?.isTemplate = true
        bar.button?.target = self
        bar.button?.action = #selector(toggle)
        item = bar

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MixerList())
        self.popover = popover
    }

    func hide() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        popover = nil
    }

    @objc private func toggle() {
        guard let item, let popover else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        VolumeList.shared.start()
        popover.show(relativeTo: item.button?.bounds ?? .zero, of: item.button!, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}
