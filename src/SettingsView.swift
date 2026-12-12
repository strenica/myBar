import AppKit
import SwiftUI

/// The settings window: a list of pages down the left, one page of settings on the right.
///
/// It used to be one form, which grew past the window and turned every visit into a scroll to find
/// the switch you came for.
struct SettingsView: View {
    @ObservedObject private var settings = Settings.shared
    // `@StateObject` rather than `@State`: the Command Line Tools on this machine ship without the
    // SwiftUI macro plugin, so `@State` fails to expand and nothing that imports SwiftUI compiles.
    @StateObject private var nav = Navigation()

    private static let heights: [Double] = [32, 36, 40, 44, 48, 56]

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 660, height: 470)
    }

    // MARK: sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Page.allCases, id: \.self) { page in
                sidebarRow(page)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 158)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private func sidebarRow(_ page: Page) -> some View {
        let selected = nav.page == page
        return Button {
            nav.page = page
        } label: {
            HStack(spacing: 7) {
                Image(systemName: page.symbol)
                    .font(.system(size: 12))
                    .frame(width: 16)
                Text(page.title)
                    .font(.system(size: 12, weight: selected ? .medium : .regular))
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(selected ? Color.accentColor : Color.clear)
            )
            .foregroundStyle(selected ? .white : .primary)
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    // MARK: pages

    @ViewBuilder
    private var detail: some View {
        switch nav.page {
        case .bar: barPage
        case .buttons: buttonsPage
        case .pins: pinsPage
        case .sleep: sleepPage
        case .about: aboutPage
        }
    }

    private var barPage: some View {
        Form {
            Section("Behaviour") {
                Toggle("Auto-hide", isOn: $settings.autoHide)
                caption("Hides the bar until the pointer reaches the bottom edge of the screen.")
                Picker("When a window covers the bar", selection: $settings.cover) {
                    Text("Stay on top").tag(CoverMode.stayOnTop)
                    Text("Step aside").tag(CoverMode.stepAside)
                }
                caption("Stay on top draws the bar over whatever slides onto it. Step aside takes it off the screen instead. Either way something that fills the whole display — a full-screen Space or a film — takes the bar away.")
                Toggle("Double-click stops at the bar", isOn: $settings.doubleClickZoom)
                caption("Takes the title-bar double-click before the window zooms, and gives the window the frame a zoom would have if the screen ended at the bar. Only the double-click: the green button and edge-drag tiling still run to the screen edge.")
            }

            Section("Appearance") {
                Picker("Height", selection: $settings.barHeight) {
                    ForEach(Self.heights, id: \.self) { height in
                        Text("\(Int(height)) pt").tag(height)
                    }
                }
                HStack(spacing: 8) {
                    Text("Background opacity")
                    Slider(value: $settings.barOpacity, in: 0.5...1, step: 0.05)
                    Text("\(Int((settings.barOpacity * 100).rounded())) %")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                caption("Below 100 % the windows behind the bar show through it, window titles included.")
            }
        }
        .formStyle(.grouped)
    }

    private var buttonsPage: some View {
        Form {
            Section("Order") {
                Toggle("Keep window order fixed", isOn: $settings.keepOrder)
                caption("Off, buttons follow window stacking: the window you click jumps to the start of the bar.")
                Toggle("Group windows by application", isOn: $settings.groupByApp)
                caption("On, the windows of one application sit together and are dragged as one. Off, every window gets its own button and can be dragged anywhere — an arrangement by window lasts until the windows close.")
            }

            Section("Size") {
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
                caption("Longer titles truncate in the middle.")
            }
        }
        .formStyle(.grouped)
    }

    private var pinsPage: some View {
        Form {
            Section("Pinned applications") {
                ColorPicker("Colour", selection: Binding(
                    get: { Color(nsColor: PinColour.nsColour(settings.pinColour)) },
                    set: { settings.pinColour = PinColour.hex(NSColor($0)) }
                ))
                caption("A pinned application keeps its place in the bar, whether or not it is running. While it has windows they are drawn in this colour; with none it is the icon alone, and clicking it starts the application. Right-click a task button to pin or unpin it.")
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
        }
        .formStyle(.grouped)
    }

    private var sleepPage: some View {
        Form {
            Section("Keep awake") {
                Toggle("Keep the display awake too", isOn: $settings.keepDisplayAwake)
                caption("On by default: the screen stays on while the cup is filled. Off, the Mac stays awake but the display can still turn off on its own timer.")
                caption("The cup at the right end of the bar holds the Mac awake. Click it to toggle; right-click it for a set number of minutes.")
            }
        }
        .formStyle(.grouped)
    }

    private var aboutPage: some View {
        Form {
            Section("myBar") {
                HStack {
                    Text("Version")
                    Spacer()
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                        .foregroundStyle(.secondary)
                }
                caption("One button per window, along the bottom edge. Changes apply as you make them.")
            }
            Section("The Dock") {
                caption("The real Dock is configured by scripts, never by this app: scripts/hide-dock.sh takes it off the screen, scripts/show-dock.sh brings it back, scripts/small-dock.sh keeps it as a reserved strip instead.")
            }
        }
        .formStyle(.grouped)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    /// What a pinned bundle is called, for the list on the pins page.
    private static func name(for bundle: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
            return bundle
        }
        return FileManager.default.displayName(atPath: url.path)
    }
}

/// Which page the settings window is showing.
final class Navigation: ObservableObject {
    @Published var page: Page = .bar
}

enum Page: String, CaseIterable {
    case bar
    case buttons
    case pins
    case sleep
    case about

    var title: String {
        switch self {
        case .bar: return "Bar"
        case .buttons: return "Buttons"
        case .pins: return "Pins"
        case .sleep: return "Sleep"
        case .about: return "About"
        }
    }

    /// SF Symbols that exist on the deployment target (macOS 14).
    var symbol: String {
        switch self {
        case .bar: return "menubar.rectangle"
        case .buttons: return "rectangle.split.3x1"
        case .pins: return "pin"
        case .sleep: return "moon"
        case .about: return "info.circle"
        }
    }
}
