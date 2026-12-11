import SwiftUI

struct SettingsView: View {
    @ObservedObject private var settings = Settings.shared

    private static let heights: [Double] = [32, 36, 40, 44, 48, 56]

    var body: some View {
        Form {
            Section("Bar") {
                Toggle("Auto-hide", isOn: $settings.autoHide)
                caption("Hides the bar until the pointer reaches the bottom edge of the screen.")
                Toggle("Reserve space for the bar", isOn: $settings.reserveSpace)
                caption("Borrows the strip macOS reserves for the Dock, so a window maximized with a double-click stops at the top of the bar instead of running under it. Only the display that holds the Dock can lend its strip; elsewhere this does nothing. Turning it on restarts the Dock to claim the space, and your Dock settings are put back when it is off or myBar quits.")
                Toggle("Hide in fullscreen", isOn: $settings.hideInFullscreen)
                caption("Steps aside while a window fills the screen — a film, a full-screen browser tab — and comes back when you leave. While “Reserve space” holds the Dock's strip, the strip goes too: the Dock gets its own settings back for the length of the film, so it hides itself and the bottom of the picture is left alone. The strip is taken again when you leave. Browsers resize their window instead of using a fullscreen Space, so this is read from the window server once a second.")
                Picker("Height", selection: $settings.barHeight) {
                    ForEach(Self.heights, id: \.self) { height in
                        Text("\(Int(height)) pt").tag(height)
                    }
                }
            }

            Section("Task buttons") {
                Toggle("Keep window order fixed", isOn: $settings.keepOrder)
                caption("Off, buttons follow window stacking: the window you click jumps to the start of the bar.")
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

            Section("Sleep") {
                Toggle("Keep the display awake too", isOn: $settings.keepDisplayAwake)
                caption("Off, the cup only stops the Mac sleeping; the screen may still turn off.")
            }

            Section("About") {
                caption("myBar lists one button per window. Changes apply as you make them.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 490)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
