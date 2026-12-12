import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject private var settings = Settings.shared

    private static let heights: [Double] = [32, 36, 40, 44, 48, 56]

    /// What a pinned bundle is called, for the list in settings.
    private static func name(for bundle: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
            return bundle
        }
        return FileManager.default.displayName(atPath: url.path)
    }

    var body: some View {
        Form {
            Section("Bar") {
                Toggle("Auto-hide", isOn: $settings.autoHide)
                caption("Hides the bar until the pointer reaches the bottom edge of the screen.")
                Picker("When a window covers the bar", selection: $settings.cover) {
                    Text("Stay on top").tag(CoverMode.stayOnTop)
                    Text("Step aside").tag(CoverMode.stepAside)
                }
                caption("Stay on top draws the bar over whatever slides onto it. Step aside takes it off the screen instead. Either way something that fills the whole display — a full-screen Space or a film — takes the bar away. Read from the window server three times a second.")
                HStack(spacing: 8) {
                    Text("Background opacity")
                    Slider(value: $settings.barOpacity, in: 0.5...1, step: 0.05)
                    Text("\(Int((settings.barOpacity * 100).rounded())) %")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                caption("Below 100 % the windows behind the bar show through it, window titles included.")
                Toggle("Double-click stops at the bar", isOn: $settings.doubleClickZoom)
                caption("Takes the title-bar double-click before the window zooms, and gives the window the frame a zoom would have if the screen ended at the bar. Only the double-click: the green button and edge-drag tiling still run to the screen edge, and the bar steps aside for those.")
                Picker("Height", selection: $settings.barHeight) {
                    ForEach(Self.heights, id: \.self) { height in
                        Text("\(Int(height)) pt").tag(height)
                    }
                }
            }

            Section("Task buttons") {
                Toggle("Keep window order fixed", isOn: $settings.keepOrder)
                caption("Off, buttons follow window stacking: the window you click jumps to the start of the bar.")
                Toggle("Group windows by application", isOn: $settings.groupByApp)
                caption("On, the windows of one application sit together and are dragged as one. Off, every window gets its own button and can be dragged anywhere — an arrangement by window lasts until the windows close.")
                Toggle("Show window titles", isOn: $settings.showTitles)
                caption("Off, buttons are icon-only.")
                HStack(spacing: 8) {
                    Text("Icon size")
                    Slider(value: $settings.iconSize, in: 12...24, step: 1)
                    Text("\(Int(settings.iconSize)) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                caption("Window icons. Buttons widen with them; they stop at the bar's height.")
                HStack(spacing: 8) {
                    Text("Maximum width")
                    Slider(value: $settings.maxButtonWidth, in: 100...320, step: 10)
                    Text("\(Int(settings.maxButtonWidth)) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }

            Section("Pins") {
                ColorPicker("Pinned colour", selection: Binding(
                    get: { Color(nsColor: PinColour.nsColour(settings.pinColour)) },
                    set: { settings.pinColour = PinColour.hex(NSColor($0)) }
                ))
                caption("A pinned application keeps a place in the bar, whether or not it is running. While it has windows they are drawn in this colour, in its place; with none, it is the icon alone and clicking it starts the application. Right-click a task button to pin or unpin it, and drag one pin onto another to swap their places.")
                if settings.pinnedApps.isEmpty {
                    Text("Nothing pinned yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.pinnedApps, id: \.self) { bundle in
                        HStack {
                            Text(Self.name(for: bundle))
                            Spacer()
                            Button("Remove") {
                                settings.pinnedApps.removeAll { $0 == bundle }
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("Sleep") {
                Toggle("Keep the display awake too", isOn: $settings.keepDisplayAwake)
                caption("On by default: the screen stays on while the cup is filled. Off, the Mac stays awake but the display can still turn off.")
            }

            Section("About") {
                caption("myBar lists one button per window. Changes apply as you make them.")
                caption("The real Dock can be hidden with scripts/hide-dock.sh and brought back with scripts/show-dock.sh.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 560)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
