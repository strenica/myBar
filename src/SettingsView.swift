import AppKit
import CoreAudio
import SwiftUI
import UniformTypeIdentifiers

/// The settings window: a list of pages down the left, one page of settings on the right.
///
/// It used to be one form, which grew past the window and turned every visit into a scroll to find
/// the switch you came for.
struct SettingsView: View {
    @ObservedObject private var settings = Settings.shared
    // `@StateObject` rather than `@State`: the Command Line Tools on this machine ship without the
    // SwiftUI macro plugin, so `@State` fails to expand and nothing that imports SwiftUI compiles.
    @StateObject private var nav = Navigation()
    @ObservedObject private var access = SystemAccess.shared
    /// Listening for the chord the user wants on a launcher row.
    @StateObject private var chords = ChordRecorder()

    /// The size the window is made: the one number the window and the view both use.
    static let size = CGSize(width: 660, height: 540)

    private static let heights: [Double] = [32, 36, 40, 44, 48, 56]
    private static let delays: [Double] = [0.2, 0.4, 0.6, 1.0]

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    // MARK: sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Self.pages, id: \.self) { page in
                sidebarRow(page)
            }
            modulesRow
            if nav.modulesOpen {
                ForEach(modulePages, id: \.self) { page in
                    sidebarRow(page, indent: 14)
                }
            }
            ForEach(Self.closingPages, id: \.self) { page in
                sidebarRow(page)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 158)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    /// The bar's own pages, in the order they are read.
    private static let pages: [Page] = [.bar, .appearance, .buttons, .access]
    private static let closingPages: [Page] = [.pins, .sleep, .about]

    /// The pages of the modules, folded under **Modules**. A module's page is listed while the module is
    /// on, and always while it is the page in front — switching a module off from its own page does not
    /// take the page out from under the pointer. The switch itself is on the Modules page, which lists
    /// every module whether it is on or not.
    private static let modules: [Page] = [.moduleMove, .moduleSwitcher, .moduleVolume,
                                          .modulePager, .moduleLauncher]

    private var modulePages: [Page] {
        Self.modules.filter { $0 == nav.page || isOn($0) }
    }

    /// Whether a module is switched on, by the page that belongs to it.
    private func isOn(_ page: Page) -> Bool {
        switch page {
        case .moduleMove: return settings.windowMove
        case .moduleSwitcher: return settings.switcher
        case .moduleVolume: return settings.appVolume
        case .modulePager: return settings.pager
        case .moduleLauncher: return settings.launcher
        default: return true
        }
    }

    /// **Modules** with its fold: the title goes to the page, the chevron opens and closes the list of
    /// module pages under it.
    private var modulesRow: some View {
        let selected = nav.page == .modules
        return HStack(spacing: 2) {
            Button {
                nav.page = .modules
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: Page.modules.symbol)
                        .font(.system(size: 12))
                        .frame(width: 16)
                    Text(Page.modules.title)
                        .font(.system(size: 12, weight: selected ? .medium : .regular))
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                nav.modulesOpen.toggle()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(nav.modulesOpen ? 0 : -90))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(nav.modulesOpen ? "Fold the modules away" : "Show the modules")
        }
        .padding(.trailing, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(selected ? Color.accentColor : Color.clear)
        )
        .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
    }

    /// One page in the sidebar. `indent` is what makes a module's page read as belonging to **Modules**.
    private func sidebarRow(_ page: Page, indent: CGFloat = 0) -> some View {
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
            .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .padding(.leading, indent)
    }

    // MARK: pages

    @ViewBuilder
    private var detail: some View {
        switch nav.page {
        case .bar: barPage
        case .appearance: appearancePage
        case .buttons: buttonsPage
        case .access: accessPage
        case .modules: modulesPage
        case .moduleMove: movePage
        case .moduleSwitcher: switcherPage
        case .moduleVolume: volumePage
        case .modulePager: pagerPage
        case .moduleLauncher: launcherPage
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
                Toggle("Stay visible over full-screen video", isOn: $settings.stayOverFullScreen)
                caption("A full-screen Space — a film, a video made full screen in the browser — normally takes the bar off the screen until you leave it. On, the bar stays drawn over the picture. It still steps aside for an ordinary window dragged over it.")
                Toggle("Double-click stops at the bar", isOn: $settings.doubleClickZoom)
                caption("Takes the title-bar double-click before the window zooms, and gives the window the frame a zoom would have if the screen ended at the bar. Only the double-click: the green button and edge-drag tiling still run to the screen edge.")
            }

            Section("Contents") {
                Toggle("Show the cup", isOn: $settings.showCup)
                caption("The cup keeps the Mac awake.")
                Toggle("Show running apps with no windows", isOn: $settings.showTray)
                caption("An application that is running with nothing open sits at the right end of the bar instead of being invisible until you press ⌘Tab. Click it to bring it back; right-click it to quit it or pin it.")
                if settings.showTray {
                    Toggle("Include Finder", isOn: $settings.trayIncludesFinder)
                    caption("Finder always runs with no windows, so it is left out unless you ask for it.")
                    Toggle("Collapse the tray into a ▴ menu", isOn: $settings.trayCollapsed)
                    caption("One arrow instead of an icon per application. Clicking it lists the applications with no window; Pin and Quit sit one level down in the same menu.")
                }
                Toggle("Show the gear", isOn: $settings.showGear)
                caption("The gear opens this window. With both hidden the bar is buttons only — right-click it for Settings… and Quit, or hold off hiding the gear until you have the layout you want.")
            }

            Section("Desktops") {
                Toggle("Show a bar on every display", isOn: $settings.allDisplays)
                caption("Off, the bar lives on the display it was launched on. On, every display gets one, in the same place, and what each bar shows is decided by the switch below. A click still brings its window forward on the display the window is on.")
                Toggle("Only the windows on that display", isOn: $settings.perDisplayRows)
                caption("Each bar then shows the windows whose screen it is, so the bar on a second display has no button for a window on the first one. Off, every bar shows every window. A window that cannot be placed keeps its button on every bar, and a window straddling two displays stays with the one holding most of it.")
                Toggle("Only this desktop", isOn: $settings.currentSpaceOnly)
                caption("macOS reports only the windows of the desktop you are on, so an application working on another desktop has nothing on the bar. Off, it appears at the right end with the applications that have no window open, and one click takes you to it. On, the bar describes this desktop and nothing else, and such an application is left out until you switch to it. A window that is minimized here always keeps its button.")
            }

            Section("Closing windows") {
                Toggle("Quit an app when its last window closes", isOn: $settings.quitWhenLastWindowCloses)
                caption("Closing the last window of an application quits it, so it does not sit in the tray. Only applications the bar watched lose a window: something that keeps a palette or a hidden panel is never touched, and macOS still asks before unsaved work is lost.")
            }
        }
        .formStyle(.grouped)
    }

    private var appearancePage: some View {
        Form {
            Section("The bar") {
                Picker("Height", selection: $settings.barHeight) {
                    // A height that came in with an exported file and is not one of these still has to
                    // show: otherwise the popup reads blank while the bar draws at that height.
                    ForEach(Self.heights.contains(settings.barHeight) ? Self.heights
                                                                      : Self.heights + [settings.barHeight],
                            id: \.self) { height in
                        Text("\(Int(height)) pt").tag(height)
                    }
                }
                colourWell("Colour", hex: $settings.barColour, fallback: .windowBackgroundColor)
                caption("Empty means the system's window colour, which follows light and dark mode.")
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

            Section("The buttons") {
                HStack(spacing: 8) {
                    Text("Corner radius")
                    Slider(value: $settings.cornerRadius, in: 0...14, step: 1)
                    Text("\(Int(settings.cornerRadius)) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                HStack(spacing: 8) {
                    Text("Spacing")
                    Slider(value: $settings.buttonSpacing, in: 0...14, step: 1)
                    Text("\(Int(settings.buttonSpacing)) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                colourWell("Focused button", hex: $settings.accentColour, fallback: .controlAccentColor)
                caption("Empty means the system's accent colour. A pinned application keeps its own colour, set on the Pins page.")
            }

            Section("Thumbnails") {
                Toggle("Show a preview while hovering a button", isOn: $settings.showThumbnails)
                caption("A small picture of the window above the bar, after the pointer has rested on its button. The picture needs the Screen Recording permission; without it the preview still names the window, so the setting does something either way.")
                if settings.showThumbnails {
                    Picker("After", selection: $settings.thumbnailDelay) {
                        ForEach(Self.delays.contains(settings.thumbnailDelay) ? Self.delays
                                                                              : Self.delays + [settings.thumbnailDelay],
                                id: \.self) { delay in
                            Text(delay == delay.rounded() ? "\(Int(delay)) s" : String(format: "%.1f s", delay))
                                .tag(delay)
                        }
                    }
                    Button("Screen Recording settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var accessPage: some View {
        Form {
            Section("Reading the bar") {
                HStack(spacing: 8) {
                    Text("Title size")
                    Slider(value: $settings.titleSize, in: Access.titleSize, step: 1)
                    Text("\(Int(settings.titleSize)) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                caption("How large window titles are drawn. The bar's height and the maximum button width still hold them in.")
                Toggle("Higher contrast", isOn: $settings.highContrast)
                caption("Stronger fills, a border around every button, minimized windows less faded.")
                Toggle("Larger cup and gear", isOn: $settings.largeControls)
                caption("Bigger targets at the right end of the bar.")
            }

            Section("Reaching the bar") {
                HStack(spacing: 8) {
                    Text("Minimum button width")
                    Slider(value: $settings.minButtonWidth, in: Access.buttonWidth, step: 2)
                    Text("\(Int(settings.minButtonWidth)) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                caption("Icon-only buttons are at least this wide, for a pointer that lands less precisely. Never narrower than the icon.")
                caption("The bar answers the pointer only: it cannot take keyboard focus, because a window that could would take it from the window you are clicking. Every button, the cup and the gear are labelled for VoiceOver.")
            }

            Section("Follow the Mac") {
                Toggle("Use the system's accessibility settings", isOn: $settings.followSystemAccessibility)
                caption("Reduce Motion turns off the slide when buttons change places; Reduce Transparency makes the bar opaque; Increase Contrast does what the switch above does. " + systemSummary)
            }
        }
        .formStyle(.grouped)
    }

    /// What the system currently asks for, so the switch above is not a leap of faith.
    private var systemSummary: String {
        var on: [String] = []
        if access.reduceMotion { on.append("Reduce Motion") }
        if access.increaseContrast { on.append("Increase Contrast") }
        if access.reduceTransparency { on.append("Reduce Transparency") }
        return on.isEmpty ? "Nothing is turned on right now." : "Right now: \(on.joined(separator: ", "))."
    }

    /// A colour well that can also be emptied, meaning "whatever the system uses".
    private func colourWell(_ title: String, hex: Binding<String>, fallback: NSColor) -> some View {
        HStack {
            ColorPicker(title, selection: Binding(
                get: {
                    hex.wrappedValue.isEmpty
                        ? Color(nsColor: fallback)
                        : Color(nsColor: PinColour.nsColour(hex.wrappedValue))
                },
                set: { hex.wrappedValue = PinColour.hex(NSColor($0)) }
            ))
            if !hex.wrappedValue.isEmpty {
                Button("System colour") { hex.wrappedValue = "" }
                    .controlSize(.small)
            }
        }
    }

    private var buttonsPage: some View {
        Form {
            Section("Order") {
                Toggle("Keep window order fixed", isOn: $settings.keepOrder)
                caption("Off, buttons follow window stacking: the window you click jumps to the start of the bar.")
                Toggle("Group windows by application", isOn: $settings.groupByApp)
                caption("On, the windows of one application sit together and are dragged as one. Off, every window gets its own button and can be dragged anywhere — an arrangement by window lasts until the windows close.")
            }

            Section("Clicking") {
                Toggle("Click the focused window to minimize it", isOn: $settings.clickToMinimize)
                caption("A click brings a window forward; clicking the window you are already looking at sends it away instead. A minimized window always comes back, never the other way round.")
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

    /// One modifier of the chord, as a switch that can never leave the chord empty.
    private func chordToggle(_ flag: CGEventFlags, _ name: String) -> some View {
        let chord = settings.windowMoveChord
        return Toggle(name, isOn: Binding(
            get: { settings.windowMoveChord.flags.contains(flag) },
            set: { wants in
                var flags = settings.windowMoveChord.flags
                if wants { flags.insert(flag) } else { flags.remove(flag) }
                settings.windowMoveChord = MoveChord(flags: flags)
            }
        ))
        .disabled(chord.flags == flag)
    }

    // MARK: modules

    /// The optional parts, one row each, and one page each. A module that is locked still draws its
    /// row, with the state it would have: a feature that vanishes is a feature nobody knows is for
    /// sale.
    ///
    /// The row carries the state, which is the reason this is a list and not three sections that
    /// grow as long as the settings inside them: "what is on" is one glance down the column, and
    /// every module reached from here is one page away from being turned off.
    private var modulesPage: some View {
        Form {
            Section("Modules") {
                moduleRow(.moduleMove, Feature.windowMove, on: settings.windowMove,
                          detail: "Hold \(settings.windowMoveChord.title) and drag a window, or right-drag to resize it.")
                moduleRow(.moduleSwitcher, Feature.switcher, on: settings.switcher,
                          detail: "\(settings.switcherChord.title) opens the panel.")
                moduleRow(.moduleVolume, Feature.appVolume, on: settings.appVolume,
                          detail: "A slider for each application, and the output.")
                moduleRow(.modulePager, Feature.pager, on: settings.pager,
                          detail: "The desktops as a row of cells.")
                moduleRow(.moduleLauncher, Feature.launcher, on: settings.launcher,
                          detail: launcherDetail)
            }
            Section("In the bar") {
                // The order the bar draws its own modules in, left to right — and the state each one is
                // in, as a button: the module's own switch is a page away, and "shown" beside an icon is
                // where a person looks to take it off the bar.
                ForEach(Array(BarModule.ordered(settings.barModules).enumerated()), id: \.element) { index, module in
                    HStack(spacing: 8) {
                        Image(systemName: module.symbol)
                            .font(.system(size: 12))
                            .frame(width: 16)
                            .foregroundStyle(.secondary)
                        Text(module.title)
                        Spacer()
                        Button {
                            setHidden(module, !isHidden(module))
                        } label: {
                            Text(isHidden(module) ? "hidden" : "shown")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(isHidden(module) ? Color.secondary : Color.accentColor)
                                .frame(minWidth: 44)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help(isHidden(module)
                              ? "Draw this module in the bar again"
                              : "Take this module off the bar, without switching it off")
                        Button {
                            move(module, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)
                        Button {
                            move(module, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == BarModule.ordered(settings.barModules).count - 1)
                    }
                }
                caption("The bar's own modules sit at its left end, before the window buttons. This is the order they are drawn in, and a module added later joins the end of the list rather than needing a preference edited by hand.")
                caption("shown and hidden are about the bar and nothing else: a hidden module is not drawn at its left end and keeps working — a hidden launcher still opens windows on its chords, with its icons gone. Turning a module off is its own switch, on its page. The place in the order is kept either way, so a module you show again comes back where it was.")
            }
            Section {
                caption("Each module is its own switch on its own page, and nothing on this one is on unless you turn it on: taking a chord away from every application, taking a keyboard chord away from the system and capturing an application's sound are all things nobody should discover by accident.")
                caption("Every switch is remembered — a module you turn off is off after a restart, and one you turn on comes back on — and switching one off stops the work it does straight away rather than at the next launch.")
            }
        }
        .formStyle(.grouped)
    }

    /// Whether a bar module is switched on: the module's own switch, asked here rather than in the
    /// module's identity, which is plain data.
    private func isHidden(_ module: BarModule) -> Bool {
        settings.hiddenModules.contains(module.rawValue)
    }

    /// What the modules page says the launcher has in it. The chords themselves are on the page: they
    /// are the user's now, and a list of five of them does not belong in a one-line detail.
    private var launcherDetail: String {
        switch settings.launchers.count {
        case 0: return "No shortcuts yet."
        case 1: return "One shortcut."
        default: return "\(settings.launchers.count) shortcuts."
        }
    }

    /// Hide a bar module, or draw it again — the bar only. The module's own switch, the one that decides
    /// whether it does anything at all, is on its page and is not touched by this.
    private func setHidden(_ module: BarModule, _ hidden: Bool) {
        var list = settings.hiddenModules.filter { $0 != module.rawValue }
        if hidden { list.append(module.rawValue) }
        settings.hiddenModules = list
    }

    /// Move a bar module up or down the order the bar draws them in.
    private func move(_ module: BarModule, by offset: Int) {
        var order = BarModule.ordered(settings.barModules)
        guard let from = order.firstIndex(of: module) else { return }
        let to = from + offset
        guard order.indices.contains(to) else { return }
        order.swapAt(from, to)
        settings.barModules = order.map(\.rawValue)
    }

    /// One module: what it is called, whether it is on, and the way into its page.
    private func moduleRow(_ page: Page, _ feature: Feature, on: Bool, detail: String) -> some View {
        Button {
            nav.page = page
        } label: {
            HStack(spacing: 10) {
                Image(systemName: page.symbol)
                    .font(.system(size: 13))
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(feature.title).font(.system(size: 12, weight: .medium))
                    Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                // The state, in the row: its switch is a page away, and a list of four modules that
                // said nothing about them would be a list of four things to open.
                Text(on ? "On" : "Off")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill((on ? Color.accentColor : Color.secondary).opacity(0.14)))
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Moving a window: the chord, how much of it the chord may grab, and whether the grab brings it
    /// forward.
    private var movePage: some View {
        Form {
            Section {
                Toggle(Feature.windowMove.title, isOn: $settings.windowMove)
                    .disabled(!Feature.windowMove.isUnlocked)
                caption(Feature.windowMove.summary)
            }
            Section("The chord") {
                // Four switches rather than a menu of chords: the chord worth having is the one the
                // applications in use leave alone, and that is not a list anyone can write down.
                ForEach(MoveChord.menu, id: \.key) { entry in
                    chordToggle(entry.flag, entry.name)
                        .disabled(!settings.windowMove)
                }
                caption("Held: \(settings.windowMoveChord.title). The last one cannot be switched off — a chord with no modifiers would take every drag in every application.")
                caption("Option alone is already taken inside window content: a rectangular selection in Terminal, a duplicate in Figma, Illustrator and Photoshop. Command is the most spoken for — a Command-drag moves a file instead of copying it in Finder.")
            }
            Section("Grab") {
                Picker("Grab", selection: $settings.windowMoveReach) {
                    ForEach(MoveReach.allCases) { reach in
                        Text(reach.title).tag(reach)
                    }
                }
                .disabled(!settings.windowMove)
                caption("Title bar only is the same band the double-click rule recognises.")
                caption("A double-click with the chord held gets the title-bar zoom anywhere on the window, and the second one puts it back. It follows the double-click switch on the Bar page, and Title bar only leaves the zoom to the title bar.")
            }
            Section("Bringing it forward") {
                Toggle("Bring the window to the front when I drag it", isOn: $settings.windowMoveFocus)
                    .disabled(!settings.windowMove)
                caption("On by default. The press a drag swallows is the click that would have raised the window, and without the raise a window in the background slides about behind the one in front of it. Off, it is moved where it lies — which is what lining two windows up side by side wants.")
            }
            Section("Resizing") {
                Toggle("Resize by right-dragging with the chord held", isOn: $settings.windowResize)
                    .disabled(!settings.windowMove)
                caption("The same chord as moving, and part of this module: hold it, press the right button on a window, and drag. Without the chord a right-button press is left entirely to the application.")
                caption("The window is four corners: the quadrant you press decides which one, so anywhere in the top-right moves the top-right corner and the one opposite stays where it is.")
                caption("Except the circle in the middle — about an eighth of the window's shorter side, never under \(Int(Resize.smallestCircle)) pt nor over \(Int(Resize.largestCircle)) pt — which resizes the whole window around its own centre: the edge you drag toward follows your hand exactly and the opposite edge mirrors it.")
                caption("A write is carried out by the application, and a resize makes it lay itself out again, so the bar writes as often as the window can take and always lands the newest position — which is what keeps a heavy window following the hand instead of trailing it.")
                caption("A chord-held right-click that does not move is handed back as a click, so a context menu still opens — on release rather than on press. A window that will not take a size keeps its gesture.")
            }
            Section {
                caption("It needs the Accessibility grant the bar already uses, and nothing else. A window in a full-screen Space, or one whose application refuses to be moved, stays where it is.")
            }
        }
        .formStyle(.grouped)
    }

    /// The keyboard switcher: which chord, and how the panel is drawn.
    private var switcherPage: some View {
        Form {
            Section {
                Toggle(Feature.switcher.title, isOn: $settings.switcher)
                    .disabled(!Feature.switcher.isUnlocked)
                caption(Feature.switcher.summary)
            }
            Section("The chord") {
                Picker("Trigger", selection: $settings.switcherChord) {
                    ForEach(SwitchChord.allCases) { chord in
                        Text(chord.title).tag(chord)
                    }
                }
                .disabled(!settings.switcher)
                caption("Option + Tab needs nothing from the system. Command + Tab does: macOS owns that shortcut and no event tap can take it, so while this module is on that chord the bar switches the system's own binding off (symbolic hotkey 1) and gives it back when you switch to Option + Tab, turn the module off or quit. It is the only thing this app ever changes outside its own preferences.")
            }
            Section("The panel") {
                Picker("Layout", selection: $settings.switcherStyle) {
                    ForEach(SwitchStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .disabled(!settings.switcher)
                // The caption explains the layout in hand, so the picker says what it did.
                caption(settings.switcherStyle.summary)
                caption("A drawing, not a behaviour: Tab and Shift-Tab move the same way in every one, the release switches, Escape stays. The panel is sized to the layout and to the screen it opens on; when there are more windows than fit, the rest are on the next page.")
                Picker("Order", selection: $settings.switcherOrder) {
                    ForEach(SwitchOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
                .disabled(!settings.switcher)
                caption(settings.switcherOrder.summary)
                Picker("Entries", selection: $settings.switcherEntries) {
                    ForEach(SwitchEntry.allCases) { entry in
                        Text(entry.title).tag(entry)
                    }
                }
                .disabled(!settings.switcher)
                caption(settings.switcherEntries.summary)
                caption("It takes \u{2318}\u{21E5} away from the Dock while it is on: hold Command, tap Tab, and let go of Command on the window you want. Escape cancels, and any other key commits and goes to the window. The rows are the windows on this screen, on this desktop — the same answer the bar gives.")
            }
        }
        .formStyle(.grouped)
    }


    /// The mixer: the output and its level at the top, then one row per running application, each
    /// with its own icon, slider and number — the Windows mixer, in this system's materials.
    private var volumePage: some View {
        Form {
            Section {
                Toggle("Set a level for each application", isOn: $settings.appVolume)
                caption("macOS has no volume of its own for an application, so a level below 100 % is done here: that application's sound is captured, scaled and played back. Applications at 100 % are not touched at all.")
                if settings.appVolume {
                    Toggle("Show a speaker in the menu bar", isOn: $settings.showVolumeItem)
                    caption("The same list, one click from the top of the screen. Off, the menu bar is left as it was.")
                }
                caption(mixerStatus)
            }

            Section("Output") {
                mixerRow(icon: Image(systemName: "hifispeaker.fill"),
                         name: deviceName, detail: "System volume", playing: true,
                         level: systemVolume.binding,
                         editing: { systemVolume.editing($0) })
            }

            Section("Applications") {
                ForEach(rows, id: \.bundleID) { app in
                    mixerRow(icon: app.icon.map { Image(nsImage: $0).resizable() }
                                ?? Image(systemName: "app.dashed"),
                             name: app.name,
                             detail: app.playing ? "playing" : "not playing",
                             playing: app.playing,
                             level: level(app.bundleID))
                }
                if rows.isEmpty { caption("Nothing is open.") }
            }

            if !asleep.isEmpty {
                Section("Set, but not running") {
                    ForEach(asleep, id: \.bundleID) { entry in
                        HStack {
                            Text(entry.bundleID).font(.system(size: 11)).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int((entry.level * 100).rounded())) %")
                                .monospacedDigit().foregroundStyle(.secondary)
                            Button("Forget") { settings.appVolumeLevels.removeValue(forKey: entry.bundleID) }
                                .buttonStyle(.link)
                        }
                    }
                    caption("A level is kept for the application, not for this window: it comes back with the application.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { VolumeList.shared.start() }
        .onDisappear { VolumeList.shared.stop() }
    }

    /// The pager: the desktops as a row of numbered cells at the left end of the bar.
    private var pagerPage: some View {
        Form {
            Section {
                Toggle("Show the desktops in the bar", isOn: $settings.pager)
                    .disabled(!Feature.pager.isUnlocked)
                caption(Feature.pager.summary)
            }
            Section("Switching") {
                Toggle("Switch instantly", isOn: $settings.pagerInstant)
                caption("Off, a click on a cell is the system's own «move a space»: about half a second of slide, and the desktop you left is gone. On, the switch is a straight request to the window server — it lands at once, but the desktop you came from stays drawn behind this one, around the edges of the window in front, until something else switches desktops.")
            }
            Section("How it reads") {
                caption("One cell per desktop, numbered in the order the desktops are: **1** is the first desktop, **2** the one to its right. The cell of the desktop you are looking at is filled with the accent colour.")
                caption("The cells stay where they are. The first time the pager sees a desktop it takes a place, and from then on it keeps it — adding a desktop puts the new one on the end, removing one closes the gap, and switching desktops moves nothing.")
                caption("A click on a cell takes you to that desktop. A click on the one you are already on does nothing, which is what the accent is for: it says «you are here».")
            }
            Section("Where it sits") {
                caption("At the left end of the bar, before the window buttons, as one of the bar's own modules. Its place in that order — and the order of any module added later — is on the Modules page, under **In the bar**.")
            }
        }
        .formStyle(.grouped)
    }

    /// The launcher: a chord per application that opens a window of it, and the same buttons in the bar.
    private var launcherPage: some View {
        Form {
            Section {
                Toggle("Open windows from a shortcut", isOn: $settings.launcher)
                    .disabled(!Feature.launcher.isUnlocked)
                caption(Feature.launcher.summary)
            }
            Section("Shortcuts") {
                if settings.launchers.isEmpty {
                    caption("Nothing to open yet. A shortcut is an application, a folder and how many windows to ask for.")
                } else {
                    ForEach(Array(settings.launchers.enumerated()), id: \.element.id) { index, entry in
                        launcherRow(index: index, entry: entry)
                    }
                }
                Button("Add a shortcut") { addLauncher() }
                    .disabled(!Feature.launcher.isUnlocked || settings.launchers.count >= Launcher.slots)
                caption("A shortcut's chord is its own: click the chord and press what you want — ⌘E, ⌥⌘T, Control-Option-1, whatever. Escape gives up, and a chord needs a modifier, because a bare letter belongs to every application.")
                caption("The chord is taken from whichever application is in front, which is the point and the price: while the module is on, ⌘E belongs to this shortcut everywhere — Use Selection for Find included.")
            }
            Section("What a window is") {
                caption("A window is a folder opened with an application — the same thing the Finder does when you open a folder with Terminal, or a terminal emulator when you hand it a directory. Nothing is controlled and nothing has to be granted: the window belongs to the application that made it.")
                caption("Terminal and editors answer every request with a window, so a count of three is three windows, on the desktop in front.")
                caption("Finder is the exception, and it is made to behave: a folder it already has a window for would be answered by bringing that window forward — from another desktop, by taking you there. So a Finder shortcut opens a window on an empty folder nobody shows, then points it at the folder you asked for. The window is new and on this desktop every time, at the price of one Automation grant for Finder, asked on the first press.")
            }
            Section("Addresses") {
                caption("A shortcut opens a folder or a web address: the folder menu on a row has Web address…, and the row takes the address instead — google.com is enough, the https:// is added when it opens. The address is handed to the application you chose, so a browser opens it the way it opens any link.")
                caption("New window asks for a window rather than a tab. It is passed to the application as --new-window with a request for a new instance, which is what the Chromium browsers understand — Helium, Chrome, Brave, Edge — and each press then makes a fresh window at the address. Applications that do not take that flag are left with a tab, which is why it is a switch and not a default.")
            }
            Section("Where it sits") {
                caption("The applications as a row of icons at the left end of the bar, in the order above, before the window buttons. A click on one opens what its chord would — the same call, so a button and a chord cannot disagree. The row's place among the bar's modules is on the Modules page, under In the bar.")
            }
        }
        .formStyle(.grouped)
        .onChange(of: chords.captured) { capture in
            guard let capture else { return }
            chords.captured = nil
            guard let index = settings.launchers.firstIndex(where: { $0.id == capture.entry }) else { return }
            setLauncher(index) { entry in
                entry.keyCode = Int(capture.key)
                entry.modifiers = capture.modifiers
            }
        }
        .onDisappear { chords.stop() }
    }

    /// One shortcut, on two lines: the chord, the application and how many windows on the first; what it
    /// opens on the second — a folder, or a web address with the option of a window of its own.
    ///
    /// Everything on it is a control that sizes itself, and nothing is a label beside a button: a path is
    /// longer than the row, and the first cut of this pushed the page wider than its window — a clipped
    /// list was the result, not a truncated string.
    private func launcherRow(index: Int, entry: LauncherEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(nsImage: Launcher.icon(for: entry.bundleID))
                    .resizable()
                    .frame(width: 16, height: 16)
                Button {
                    chords.toggle(entry.id)
                } label: {
                    Text(chords.waiting == entry.id
                         ? "Press…"
                         : Launcher.title(Launcher.chord(for: entry, at: index)))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(chords.waiting == entry.id ? Color.accentColor : Color.secondary)
                        .frame(width: 56, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .help("Click, then press the chord to give this shortcut")
                Menu(Launcher.name(for: entry.bundleID)) {
                    ForEach(runningApps, id: \.bundleID) { app in
                        Button(app.name) { setLauncher(index) { $0.bundleID = app.bundleID } }
                    }
                    Divider()
                    Button("Choose an application…") { chooseApplication(index) }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer(minLength: 6)
                Text("\(entry.count)")
                    .font(.system(size: 11, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Stepper(value: Binding(
                    get: { entry.count },
                    set: { value in setLauncher(index) { $0.count = value } }
                ), in: 1...Launcher.mostWindows) { EmptyView() }
                    .labelsHidden()
                    .fixedSize()
                Button {
                    removeLauncher(entry)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove this shortcut")
            }
            if entry.url != nil {
                HStack(spacing: 8) {
                    TextField("google.com", text: Binding(
                        get: { entry.url ?? "" },
                        set: { value in setLauncher(index) { $0.url = value } }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .frame(minWidth: 120, maxWidth: 280)
                    .help("The web address this shortcut opens. google.com is enough — the https:// is added.")
                    Toggle("New window", isOn: Binding(
                        get: { entry.newWindow ?? false },
                        set: { value in setLauncher(index) { $0.newWindow = value } }
                    ))
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Ask for a window rather than a tab. Chromium browsers understand it — Helium, Chrome, Brave, Edge.")
                    Spacer(minLength: 6)
                    Menu {
                        ForEach(Self.commonFolders, id: \.path) { folder in
                            Button(Launcher.folderTitle(folder.path)) {
                                setLauncher(index) { $0.url = nil; $0.folder = folder.path }
                            }
                        }
                        Divider()
                        Button("Choose a folder…") { chooseFolder(index) }
                    } label: {
                        Label("Folder", systemImage: "folder")
                            .font(.system(size: 10))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Open a folder with this application instead of an address")
                }
            } else {
                HStack(spacing: 8) {
                    Menu(Launcher.folderTitle(entry.folder)) {
                        ForEach(Self.commonFolders, id: \.path) { folder in
                            Button(Launcher.folderTitle(folder.path)) {
                                setLauncher(index) { $0.folder = folder.path }
                            }
                        }
                        Divider()
                        Button("Choose a folder…") { chooseFolder(index) }
                        Divider()
                        Button("Web address…") { setLauncher(index) { $0.url = "" } }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help(Launcher.shortened(entry.folder))
                    Spacer(minLength: 6)
                }
            }
        }
        .padding(.vertical, 2)
    }

    /// The folders a shortcut is likely to want, one click away. Anything else is the panel.
    private static var commonFolders: [URL] {
        ["", "Desktop", "Documents", "Downloads"].map { name in
            name.isEmpty ? URL(fileURLWithPath: NSHomeDirectory())
                         : URL(fileURLWithPath: NSHomeDirectory() + "/" + name)
        }
    }

    /// The applications that could answer a folder, which is what a launcher entry asks for: the ones
    /// running now, since those are the ones a user is thinking about. **Choose an application…** is
    /// there for everything else, and for an application that has quit.
    private var runningApps: [(bundleID: String, name: String)] {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .compactMap { app -> (bundleID: String, name: String)? in
                guard let bundle = app.bundleIdentifier else { return nil }
                return (bundle, app.localizedName ?? Launcher.name(for: bundle))
            }
        var seen: Set<String> = []
        return apps.filter { seen.insert($0.bundleID).inserted }.sorted { $0.name < $1.name }
    }

    private func addLauncher() {
        guard settings.launchers.count < Launcher.slots else { return }
        // A new row is a Finder window on the home folder: the one every Mac can answer, so the row
        // works before it is edited rather than being a shortcut to nowhere.
        settings.launchers.append(LauncherEntry(bundleID: "com.apple.finder", folder: "~"))
    }

    private func removeLauncher(_ entry: LauncherEntry) {
        settings.launchers.removeAll { $0.id == entry.id }
    }

    /// Edit one entry by its identity, not its place: a removal between two renders would otherwise
    /// put a change on the row that took the removed one's index.
    private func setLauncher(_ index: Int, _ change: (inout LauncherEntry) -> Void) {
        guard settings.launchers.indices.contains(index) else { return }
        var entry = settings.launchers[index]
        change(&entry)
        settings.launchers[index] = entry
    }

    private func chooseApplication(_ index: Int) {
        let panel = NSOpenPanel()
        panel.title = "Choose an application"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url)?.bundleIdentifier else { return }
        setLauncher(index) { $0.bundleID = bundle }
    }

    private func chooseFolder(_ index: Int) {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = Launcher.folder(settings.launchers.indices.contains(index)
                                             ? settings.launchers[index].folder : "~")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setLauncher(index) { entry in
            entry.folder = url.path
            entry.url = nil
        }
    }

    /// One line of the mixer: icon, name, slider, number.
    private func mixerRow(icon: Image, name: String, detail: String, playing: Bool,
                          level: Binding<Double>, editing: ((Bool) -> Void)? = nil) -> some View {
        HStack(spacing: 10) {
            icon
                .renderingMode(.original)
                .aspectRatio(contentMode: .fit)
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.system(size: 12))
                Text(detail).font(.system(size: 9)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Slider(value: level, in: 0...1, onEditingChanged: { editing?($0) })
                .frame(width: 150)
            Text("\(Int((level.wrappedValue * 100).rounded()))")
                .font(.system(size: 11, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
        }
        .opacity(playing ? 1 : 0.7)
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

    /// The rows: every running application, the ones making a sound first.
    private var rows: [AudioApp] {
        AppVolume.rows(running: volumeApps, saved: settings.appVolumeLevels)
    }

    private var asleep: [(bundleID: String, level: Double)] {
        AppVolume.asleep(running: volumeApps, saved: settings.appVolumeLevels)
    }

    @ObservedObject private var volume = VolumeList.shared
    /// Held so the output lane repaints when it changes, and never reads the device while drawing.
    @ObservedObject private var systemVolume = SystemVolumeModel.shared
    private var volumeApps: [AudioApp] { volume.apps }

    /// What the mixer is doing, said plainly, because "no sound from that app" is the failure this
    /// module can cause and the first thing to look at.
    private var mixerStatus: String {
        guard #available(macOS 14.2, *) else {
            return "This Mac is older than macOS 14.2, which is where capturing one application's audio arrived. The levels are kept, and do nothing here."
        }
        let mixer = AppVolumeMixer.shared
        if mixer.teardown != 0 {
            return "The audio graph could not be taken apart (status \(mixer.teardown)). Switch this off and back on, or restart the bar, to give every application its own sound again."
        }
        if mixer.isRunning {
            return "Running, with \(mixer.tapCount) application(s) captured. Switching this off, or quitting the bar, gives every application its own sound back."
        }
        return "Not running yet: it starts as soon as an application is below 100 %. The first time, macOS asks for permission to capture another application's audio."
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
                // The bundle's own icon, so the About page says what the thing in the Applications folder
                // looks like. `applicationIconImage` is that icon; the named fallback is what macOS shows
                // for a bundle that has none.
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage())
                        .resizable()
                        .frame(width: 56, height: 56)
                        .accessibilityLabel("myBar icon")
                    Text("myBar")
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                }
                HStack {
                    Text("Version")
                    Spacer()
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                        .foregroundStyle(.secondary)
                }
                caption("One button per window, along the bottom edge. Changes apply as you make them.")
            }
            Section("Settings file") {
                HStack(spacing: 8) {
                    Button("Export…") { exportSettings() }
                    Button("Import…") { importSettings() }
                }
                caption("One file holding every setting, the pinned applications and the arrangement of the bar. Export it before a reinstall, import it on another Mac, or keep it as a backup — importing replaces the settings wholesale and applies them straight away.")
            }
            Section("Reset") {
                Button("Stop every interception") { stopIntercepting() }
                caption("The bar keeps drawing, and stops watching the keyboard and the mouse: window moving and resizing, the switcher and the double-click tap all go off. Nothing outside this Mac's own preferences is left changed — the one thing that is not a preference is the system's command-tab binding, and switching the switcher off above puts it straight back — so this and Quit are the same thing said twice, and Quit takes the bar off the screen as well.")
                Button("Restore the defaults…") { confirmRestore() }
                caption("Puts every setting on these pages back the way it shipped. " + Self.restoreKeeps)
            }
            Section("The Dock") {
                caption("The real Dock is configured by scripts, never by this app: scripts/hide-dock.sh takes it off the screen, scripts/show-dock.sh brings it back, scripts/small-dock.sh keeps it as a reserved strip instead.")
            }
        }
        .formStyle(.grouped)
    }

    /// Write the whole preferences domain to a file the user picks.
    private func exportSettings() {
        let panel = NSSavePanel()
        panel.title = "Export myBar settings"
        panel.nameFieldStringValue = "myBar-settings.plist"
        panel.allowedContentTypes = [.propertyList]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsFile.export(to: url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Read a settings file back over the current domain, then reload the live object so the bar
    /// changes without a relaunch.
    private func importSettings() {
        let panel = NSOpenPanel()
        panel.title = "Import myBar settings"
        panel.allowedContentTypes = [.propertyList]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsFile.restore(from: url)
            settings.reload()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Everything the bar does with an event tap, off in one click. Its settings are left alone, so
    /// turning one back on is a switch, not a re-setup.
    private func stopIntercepting() {
        settings.windowMove = false
        settings.switcher = false
        settings.doubleClickZoom = false
    }

    /// Asked before it happens: the button cannot be undone, and a settings window that quietly
    /// throws away a carefully arranged bar is worse than no button.
    private func confirmRestore() {
        let alert = NSAlert()
        alert.messageText = "Restore every setting to its default?"
        alert.informativeText = Self.restoreKeeps
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        if alert.runModal() == .alertFirstButtonReturn {
            settings.restoreDefaults()
        }
    }

    /// What a restore keeps, said once: the caption and the alert above are the same promise.
    private static let restoreKeeps = "Pinned applications, the arrangement of the bar and the window frames remembered for the double-click are kept."

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    /// What a pinned bundle is called, for the list on the pins page.
    ///
    /// Resolved once: `body` runs again on every publish while the page is open — each step of the
    /// colour well included — and each answer is a LaunchServices round trip plus a stat per pin.
    private static var resolvedNames: [String: String] = [:]

    private static func name(for bundle: String) -> String {
        if let known = resolvedNames[bundle] { return known }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
            // The miss is cached too: a pin whose application has been moved or deleted was asked
            // about again on every render, which is the round trip this is here to avoid.
            resolvedNames[bundle] = bundle
            return bundle
        }
        let name = FileManager.default.displayName(atPath: url.path)
        resolvedNames[bundle] = name
        return name
    }
}

/// Which page the settings window is showing.
final class Navigation: ObservableObject {
    @Published var page: Page = .bar
    /// Whether the modules list in the sidebar is unfolded. Session state, not a setting: it is how this
    /// window is being used right now, and a fresh one opens with the modules in sight.
    @Published var modulesOpen = true
}

enum Page: String, CaseIterable {
    case bar
    case appearance
    case buttons
    case access
    case modules
    case moduleMove
    case moduleSwitcher
    case moduleVolume
    case modulePager
    case moduleLauncher
    case pins
    case sleep
    case about

    var title: String {
        switch self {
        case .bar: return "Bar"
        case .appearance: return "Appearance"
        case .buttons: return "Buttons"
        case .access: return "Access"
        case .modules: return "Modules"
        case .moduleMove: return "Move"
        case .moduleSwitcher: return "Switcher"
        case .moduleVolume: return "Volume"
        case .modulePager: return "Pager"
        case .moduleLauncher: return "Launcher"
        case .pins: return "Pins"
        case .sleep: return "Sleep"
        case .about: return "About"
        }
    }

    /// SF Symbols that exist on the deployment target (macOS 14).
    var symbol: String {
        switch self {
        case .bar: return "menubar.rectangle"
        case .appearance: return "paintpalette"
        case .buttons: return "rectangle.split.3x1"
        case .access: return "figure.stand"
        case .modules: return "puzzlepiece.extension"
        case .moduleMove: return "arrow.up.and.down.and.arrow.left.and.right"
        case .moduleSwitcher: return "rectangle.on.rectangle"
        case .moduleVolume: return "speaker.wave.2"
        case .modulePager: return "rectangle.split.2x1"
        case .moduleLauncher: return "rectangle.badge.plus"
        case .pins: return "pin"
        case .sleep: return "moon"
        case .about: return "info.circle"
        }
    }
}
