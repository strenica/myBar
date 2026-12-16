import AppKit
import SwiftUI

struct BarView: View {
    /// The bar's own coordinate space: the buttons report their places in it, and the drag works in
    /// the same numbers.
    static let space = "myBar.bar"

    @ObservedObject var model: BarModel
    /// The desktops, when that module is on: drawn at the left end of the bar like any other module.
    @ObservedObject var pager: PagerWatcher
    /// The drag in progress, if any: the buttons report their places to it and dim while it carries
    /// one of them.
    @ObservedObject var drag: DragControl
    /// The display this bar is on, so its row can be about that screen alone.
    let displayID: CGDirectDisplayID?
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var access = SystemAccess.shared

    private var row: [BarItem] { model.items(on: displayID) }

    var body: some View {
        // One read for both uses: `row` filters the whole window list and re-lays it out per call.
        let row = self.row
        return HStack(spacing: CGFloat(settings.buttonSpacing)) {
            // The bar's own modules, left to right in the order the settings page puts them. Each one
            // is a view of its own, so a module added later is a case here and a place in the list.
            ForEach(BarModule.visible(BarModule.ordered(settings.barModules),
                                      hidden: settings.hiddenModules)) { module in
                switch module {
                case .pager:
                    if settings.pager {
                        PagerStrip(pager: pager, barHeight: CGFloat(settings.barHeight))
                    }
                case .launcher:
                    if settings.launcher {
                        LauncherStrip()
                    }
                }
            }
            if model.trusted {
                ForEach(row) { item in
                    if item.windows.isEmpty {
                        // A pinned application that is not running: the icon alone, in its place.
                        LaunchButton(item: item, model: model, drag: drag)
                            .place("e-\(item.id)", for: item.id, in: drag) { model.open(item) }
                            .opacity(drag.key == item.id ? 0.35 : 1)
                    } else {
                        ForEach(item.windows) { window in
                            TaskButton(window: window,
                                       model: model,
                                       key: item.id,
                                       tint: item.isPinned ? pinColour : nil,
                                       drag: drag)
                                .place("w\(window.id)", for: item.id, in: drag) {
                                    // The window is looked up when the click happens: the closure
                                    // outlives the layout it was made in.
                                    model.click(windowID: window.id,
                                                clickToMinimize: settings.clickToMinimize)
                                }
                                .opacity(drag.key == item.id ? 0.35 : 1)
                        }
                    }
                }
                if row.isEmpty {
                    Text("no windows")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                }
            } else {
                PermissionPrompt()
            }
            Spacer(minLength: 0)
            if settings.showTray, !model.tray.isEmpty {
                if settings.trayCollapsed {
                    TrayMenuButton(apps: model.tray, model: model)
                } else {
                    ForEach(model.tray) { app in
                        TrayButton(app: app, model: model)
                    }
                }
            }
            if settings.showCup {
                CaffeineControl()
            }
            if settings.showGear {
                Button {
                    SettingsWindowController.shared.present()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: controlSymbol))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .frame(width: controlWidth, height: CGFloat(settings.barHeight))
                .contentShape(Rectangle())
                .help("myBar settings")
                .accessibilityLabel("myBar Settings")
            }
        }
        // The buttons slide to their new places instead of jumping — except while a drag is on: the
        // drag works from the frames the layout reports, and frames caught mid-slide make it land a
        // slot off.
        .animation(drag.key != nil || reducedMotion ? nil : .easeOut(duration: 0.14),
                   value: row.map(\.id))
        .onChange(of: drag.key) { key in
            if key != nil { Thumbnails.shared.cancel() }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .coordinateSpace(name: BarView.space)
        .onPreferenceChange(PillPlacesKey.self) { places in
            drag.places = places.places
        }
        .background {
            // LSUIElement means no Dock icon and no menu bar, so settings and quitting have to
            // live on the bar itself.
            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .contextMenu {
                    Button("Settings…") { SettingsWindowController.shared.present() }
                    Toggle("Auto-hide", isOn: $settings.autoHide)
                    Toggle("Window titles", isOn: $settings.showTitles)
                    Picker("When covered", selection: $settings.cover) {
                        Text("Stay on top").tag(CoverMode.stayOnTop)
                        Text("Step aside").tag(CoverMode.stepAside)
                    }
                    Divider()
                    Button("Quit myBar") { Quit.theBar() }
                }
        }
        .background {
            // Solid by default: a window slid under the bar must not read through it. The opacity
            // is a setting for anyone who wants that anyway — unless the system is asking for less
            // transparency, in which case the bar is opaque.
            Rectangle().fill(barBackground)
        }
        .overlay(alignment: .top) {
            Rectangle().fill(.separator).frame(height: 1)
        }
    }

    /// The colour a pin is drawn in, picked in the settings window.
    private var pinColour: Color {
        Color(nsColor: PinColour.nsColour(settings.pinColour))
    }

    /// The bar's own colour and opacity, after the system's transparency preference has had its say.
    private var barBackground: Color {
        let base = settings.barColour.isEmpty
            ? Color(nsColor: .windowBackgroundColor)
            : Color(nsColor: PinColour.nsColour(settings.barColour))
        return base.opacity(Access.opacity(user: settings.barOpacity, reduceTransparency: followsSystem && access.reduceTransparency))
    }

    private var followsSystem: Bool { settings.followSystemAccessibility }
    private var reducedMotion: Bool { followsSystem && access.reduceMotion }

    /// The gear and the cup, at the size asked for.
    private var controlSymbol: CGFloat { settings.largeControls ? 15 : 12 }
    private var controlWidth: CGFloat { settings.largeControls ? 34 : 26 }
}

/// A running application with no window, in the tray at the right end: the icon alone. A click brings
/// it back, a right-click quits it or gives it a place in the row.
private struct TrayButton: View {
    let app: TrayApp
    @ObservedObject var model: BarModel
    @ObservedObject private var settings = Settings.shared
    @StateObject private var hover = HoverState()

    var body: some View {
        Group {
            if let icon = app.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: iconSide, height: iconSide)
                    .opacity(hover.isOver ? 1 : 0.75)
            } else {
                Image(systemName: "app.dashed")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .frame(width: iconSide + 8)
        .frame(height: CGFloat(settings.barHeight) - 8)
        .background(
            RoundedRectangle(cornerRadius: CGFloat(settings.cornerRadius))
                .fill(Color.primary.opacity(hover.isOver ? 0.16 : 0.06))
        )
        .contentShape(RoundedRectangle(cornerRadius: CGFloat(settings.cornerRadius)))
        .onHover { hover.isOver = $0 }
        .onTapGesture { model.activate(app) }
        .contextMenu {
            Button("Activate \(app.name)") { model.activate(app) }
            if app.bundleID != nil {
                Button("Pin \(app.name)") { model.pin(app) }
            }
            Divider()
            Button("Quit \(app.name)") { model.quit(app) }
        }
        .help("\(app.name) — running, no window")
        .accessibilityLabel("\(app.name), running with no window")
        .accessibilityHint("Brings the application forward")
    }

    private var iconSide: CGFloat {
        min(CGFloat(settings.iconSize), CGFloat(settings.barHeight) - 16)
    }
}

/// The tray as one ▴ button instead of an icon per application.
///
/// The list opens with the applications themselves, because bringing one back is what the tray is
/// for; Pin and Quit are one level down, since they are the rarer thing to do and a flat menu of
/// three verbs per application is unreadable past two applications.
private struct TrayMenuButton: View {
    let apps: [TrayApp]
    @ObservedObject var model: BarModel
    @ObservedObject private var settings = Settings.shared
    @StateObject private var hover = HoverState()

    var body: some View {
        Menu {
            ForEach(apps) { app in
                Button { model.activate(app) } label: {
                    if let icon = app.icon {
                        Label { Text(app.name) } icon: { Image(nsImage: icon) }
                    } else {
                        Text(app.name)
                    }
                }
            }
            Divider()
            Menu("Pin") {
                ForEach(apps.filter { $0.bundleID != nil }) { app in
                    Button(app.name) { model.pin(app) }
                }
            }
            Menu("Quit") {
                ForEach(apps) { app in
                    Button(app.name) { model.quit(app) }
                }
            }
        } label: {
            Image(systemName: "chevron.up")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hover.isOver ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: 20, height: CGFloat(settings.barHeight) - 8)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .onHover { hover.isOver = $0 }
        .help("Running apps with no windows")
        .accessibilityLabel("Running apps with no windows")
        .accessibilityHint("Opens a list of them")
    }
}

/// A pinned application with no windows: the icon alone, and a click starts it.
private struct LaunchButton: View {
    let item: BarItem
    @ObservedObject var model: BarModel
    @ObservedObject var drag: DragControl
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var access = SystemAccess.shared
    @StateObject private var hover = HoverState()

    var body: some View {
        Group {
            if let icon = item.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: iconSide, height: iconSide)
            } else {
                Image(systemName: "app.dashed")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 6)
        .frame(width: Access.iconButtonWidth(minimum: settings.minButtonWidth, iconSide: iconSide))
        .frame(height: CGFloat(settings.barHeight) - 4)
        .background(RoundedRectangle(cornerRadius: corner).fill(tint))
        .overlay {
            if contrast {
                RoundedRectangle(cornerRadius: corner).stroke(Color.primary.opacity(0.45), lineWidth: 1)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: corner))
        .onHover { hover.isOver = $0 }
        .contextMenu {
            Button("Open \(item.name)") { model.open(item) }
            Divider()
            Button("Unpin") { model.unpin(item) }
        }
        .help("\(item.name) — pinned")
        .accessibilityLabel("\(item.name), pinned, not running")
        .accessibilityHint("Starts the application")
    }

    private var iconSide: CGFloat {
        min(CGFloat(settings.iconSize), CGFloat(settings.barHeight) - 12)
    }

    private var tint: Color {
        let colour = Color(nsColor: PinColour.nsColour(settings.pinColour))
        if contrast { return colour.opacity(hover.isOver ? 0.8 : 0.6) }
        return colour.opacity(hover.isOver ? 0.5 : 0.35)
    }

    private var corner: CGFloat { CGFloat(settings.cornerRadius) }

    private var contrast: Bool {
        Access.highContrast(user: settings.highContrast,
                            system: settings.followSystemAccessibility && access.increaseContrast)
    }
}

private struct TaskButton: View {
    let window: TaskWindow
    @ObservedObject var model: BarModel
    /// The entry this button belongs to, which is what a drag carries and a drop reports.
    let key: String
    /// Set when the application is pinned: the button is drawn in the pin colour.
    let tint: Color?
    @ObservedObject var drag: DragControl
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var access = SystemAccess.shared
    // `@StateObject` rather than `@State`: the Command Line Tools on this machine ship without the
    // SwiftUI macro plugin, so `@State` fails to expand and nothing that imports SwiftUI compiles.
    // A property wrapper does the same job here.
    @StateObject private var hover = HoverState()

    var body: some View {
        HStack(spacing: 6) {
            if let icon = window.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: iconSide, height: iconSide)
                    .opacity(window.isMinimized ? (contrast ? 0.8 : 0.55) : 1)
            }
            if settings.showTitles {
                Text(window.title)
                    .font(.system(size: CGFloat(settings.titleSize),
                                  weight: window.isFrontmost ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(window.isMinimized ? .secondary : .primary)
            }
        }
        .padding(.horizontal, settings.showTitles ? 8 : 6)
        // Icon-only buttons are sized to the icon, or wider if the user asked for a bigger target.
        // A max width would let the stack spread them out into wide empty pills, which is not what
        // "just the icons" means.
        .frame(maxWidth: settings.showTitles
               ? CGFloat(settings.maxButtonWidth)
               : Access.iconButtonWidth(minimum: settings.minButtonWidth, iconSide: iconSide),
               alignment: settings.showTitles ? .leading : .center)
        // The pill fills the bar, so what the eye sees is exactly the click target. Leaving it
        // at text height left dead strips above and below it that did nothing when clicked.
        .frame(height: CGFloat(settings.barHeight) - 4)
        .background(RoundedRectangle(cornerRadius: corner).fill(background))
        .overlay {
            if contrast {
                RoundedRectangle(cornerRadius: corner).stroke(Color.primary.opacity(0.45), lineWidth: 1)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: corner))
        .onHover { over in
            hover.isOver = over
            // The preview is worth nothing while a drag is in progress: the pointer is holding a
            // button, not looking for a window.
            if over, drag.key == nil {
                Thumbnails.shared.hover(window, after: settings.thumbnailDelay)
            } else {
                Thumbnails.shared.leave()
            }
        }
        .overlay(MiddleClickView { window.close(); model.refresh() })
        .contextMenu {
            Button("Minimize") { window.minimize(); model.refresh() }
            Button("Close") { window.close(); model.refresh() }
            if let bundle = window.bundleID {
                Divider()
                if settings.pinnedApps.contains(bundle) {
                    Button("Unpin \(window.appName)") { model.togglePin(for: window) }
                } else {
                    Button("Pin \(window.appName)") { model.togglePin(for: window) }
                }
            }
        }
        .help("\(window.appName) — \(window.title)")
        .accessibilityLabel("\(window.appName), \(window.title)")
        .accessibilityHint(window.isMinimized
                           ? "Minimized. Brings the window back."
                           : (settings.clickToMinimize ? "Brings the window forward, or sends it away if it is the one in front" : "Brings the window forward"))
    }

    /// An icon must never outgrow the bar it sits in.
    private var iconSide: CGFloat {
        min(CGFloat(settings.iconSize), CGFloat(settings.barHeight) - 12)
    }

    private var corner: CGFloat { CGFloat(settings.cornerRadius) }

    private var contrast: Bool {
        Access.highContrast(user: settings.highContrast,
                            system: settings.followSystemAccessibility && access.increaseContrast)
    }

    /// The focused button's colour: the system's accent unless the user picked one.
    private var accent: Color {
        settings.accentColour.isEmpty
            ? Color.accentColor
            : Color(nsColor: PinColour.nsColour(settings.accentColour))
    }

    private var background: Color {
        if let tint {
            return tint.opacity(window.isFrontmost ? (contrast ? 0.75 : 0.55) : (contrast ? 0.55 : 0.35))
        }
        if window.isFrontmost { return accent.opacity(contrast ? 0.6 : 0.35) }
        return Color.primary.opacity(hover.isOver ? (contrast ? 0.3 : 0.16) : (contrast ? 0.18 : 0.07))
    }
}

/// Reports a button's frame to the drag, so a press can tell which button it landed on and a drag can
/// tell when the pointer has crossed the next one's middle.
private struct PlaceReporter: ViewModifier {
    let slot: String
    let key: String
    let drag: DragControl
    let click: () -> Void

    func body(content: Content) -> some View {
        content
            // Reported here rather than by the button itself, so the drag learns the *button* the
            // pointer is on: an application with three windows has three buttons and one entry.
            .onHover { drag.hover(slot, inside: $0) }
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: PillPlacesKey.self,
                        value: PillPlaces(places: [
                            slot: PillPlace(key: key,
                                            frame: proxy.frame(in: .named(BarView.space)),
                                            click: click)
                        ])
                    )
                }
            }
    }
}

extension View {
    /// Report this button's place, and what a click on it does. The drag runs the click itself: a
    /// SwiftUI tap gesture is cancelled by the first drag event, so a click with a couple of points of
    /// wobble in it would otherwise do nothing.
    fileprivate func place(_ slot: String,
                           for key: String,
                           in drag: DragControl,
                           click: @escaping () -> Void) -> some View {
        modifier(PlaceReporter(slot: slot, key: key, drag: drag, click: click))
    }
}

/// Whether the pointer is over a task button. See the note on `hover` above for why this is an
/// object rather than `@State`.
private final class HoverState: ObservableObject {
    @Published var isOver = false
}

/// SwiftUI has no middle-click, and the middle button is reserved for closing a window. This view claims
/// the hit test only while a middle click is being routed, so left clicks fall through to
/// the SwiftUI button underneath.
private struct MiddleClickView: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> NSView {
        let view = MiddleHitView()
        view.action = action
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? MiddleHitView)?.action = action
    }
}

private final class MiddleHitView: NSView {
    var action: (() -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent, event.type == .otherMouseDown else { return nil }
        return super.hitTest(point)
    }

    override func otherMouseDown(with event: NSEvent) {
        action?()
    }
}

private struct PermissionPrompt: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("myBar needs Accessibility access to list windows")
                .font(.system(size: 11))
            Button("Open Settings") {
                AX.requestTrust()
                AX.openAccessibilitySettings()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 8)
    }
}


/// The cup: click toggles "stay awake", right-click picks a duration. Always visible — a control
/// that only appears while it is on cannot be found in order to turn it on.
private struct CaffeineControl: View {
    @ObservedObject private var caffeine = Caffeine.shared
    @ObservedObject private var settings = Settings.shared

    private static let durations = [5, 10, 15, 20, 30, 60]

    var body: some View {
        HStack(spacing: 4) {
            if let label = caffeine.remainingLabel {
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Image(systemName: caffeine.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                .font(.system(size: settings.largeControls ? 15 : 12))
                .foregroundStyle(caffeine.isActive ? Color.accentColor : Color.secondary)
        }
        .padding(.horizontal, settings.largeControls ? 10 : 6)
        .frame(height: CGFloat(settings.barHeight))
        .contentShape(Rectangle())
        .onTapGesture { caffeine.toggle() }
        .contextMenu {
            if caffeine.isActive {
                Button("Turn off") { caffeine.stop() }
                Divider()
            }
            ForEach(Self.durations, id: \.self) { minutes in
                Button("\(minutes) minutes") { caffeine.start(minutes: minutes) }
            }
            Button("Until I turn it off") { caffeine.start(seconds: nil) }
        }
        .help(helpText)
        .accessibilityLabel(caffeine.isActive ? "Keep the Mac awake, on" : "Keep the Mac awake, off")
        .accessibilityHint("Click to toggle; right-click for a set number of minutes")
    }

    private var helpText: String {
        guard caffeine.isActive else { return "Keep the Mac awake" }
        guard let endsAt = caffeine.endsAt else { return "Awake until you turn it off — click to stop" }
        return "Awake until \(endsAt.formatted(date: .omitted, time: .shortened)) — click to stop"
    }
}
