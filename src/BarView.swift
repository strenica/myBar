import AppKit
import SwiftUI

struct BarView: View {
    @ObservedObject var model: BarModel
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        HStack(spacing: 4) {
            if model.trusted {
                ForEach(model.items) { item in
                    if item.windows.isEmpty {
                        // A pinned application that is not running: the icon alone, in its place.
                        LaunchButton(item: item, model: model)
                    } else {
                        ForEach(item.windows) { window in
                            TaskButton(window: window,
                                       model: model,
                                       key: item.id,
                                       tint: item.isPinned ? pinColour : nil)
                        }
                    }
                }
                if model.items.isEmpty {
                    Text("no windows")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                }
            } else {
                PermissionPrompt()
            }
            Spacer(minLength: 0)
            CaffeineControl()
            Button {
                SettingsWindowController.shared.present()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .frame(width: 26, height: CGFloat(settings.barHeight))
            .contentShape(Rectangle())
            .help("myBar settings")
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            // LSUIElement means no Dock icon and no menu bar, so settings and quitting have to
            // live on the bar itself.
            //
            // The empty part of the bar is also the drop target that puts a dragged button last: a
            // drop on a button always lands *in front of* it, so without this the last place could
            // never be reached.
            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .onDrop(of: [.text], delegate: TaskDrop(target: nil, model: model))
                .contextMenu {
                    Button("Settings…") { SettingsWindowController.shared.present() }
                    Toggle("Auto-hide", isOn: $settings.autoHide)
                    Toggle("Window titles", isOn: $settings.showTitles)
                    Picker("When covered", selection: $settings.cover) {
                        Text("Stay on top").tag(CoverMode.stayOnTop)
                        Text("Step aside").tag(CoverMode.stepAside)
                    }
                    Divider()
                    Button("Quit myBar") { NSApp.terminate(nil) }
                }
        }
        .background {
            // Solid by default: a window slid under the bar must not read through it. The opacity
            // is a setting for anyone who wants that anyway.
            Rectangle().fill(Color(nsColor: .windowBackgroundColor).opacity(settings.barOpacity))
        }
        .overlay(alignment: .top) {
            Rectangle().fill(.separator).frame(height: 1)
        }
    }

    /// The colour a pin is drawn in, picked in the settings window.
    private var pinColour: Color {
        Color(nsColor: PinColour.nsColour(settings.pinColour))
    }
}

/// A pinned application with no windows: the icon alone, and a click starts it.
private struct LaunchButton: View {
    let item: BarItem
    @ObservedObject var model: BarModel
    @ObservedObject private var settings = Settings.shared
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
        .frame(width: iconSide + 12)
        .frame(height: CGFloat(settings.barHeight) - 4)
        .background(RoundedRectangle(cornerRadius: 5).fill(tint))
        .contentShape(RoundedRectangle(cornerRadius: 5))
        .onHover { hover.isOver = $0 }
        .onTapGesture { model.open(item) }
        .onDrag {
            model.dragging = item.id
            return NSItemProvider(object: item.id as NSString)
        }
        .onDrop(of: [.text], delegate: TaskDrop(target: item.id, model: model))
        .contextMenu {
            Button("Open \(item.name)") { model.open(item) }
            Divider()
            Button("Unpin") { model.unpin(item) }
        }
        .help("\(item.name) — pinned")
    }

    private var iconSide: CGFloat {
        min(CGFloat(settings.iconSize), CGFloat(settings.barHeight) - 12)
    }

    private var tint: Color {
        let colour = Color(nsColor: PinColour.nsColour(settings.pinColour))
        return colour.opacity(hover.isOver ? 0.5 : 0.35)
    }
}

/// Drops one button on another: the dragged entry takes the target's place. A nil target is the
/// empty part of the bar, which puts it last.
private struct TaskDrop: DropDelegate {
    let target: String?
    let model: BarModel

    func validateDrop(info: DropInfo) -> Bool {
        model.dragging != nil
    }

    func dropEntered(info: DropInfo) {
        guard let dragging = model.dragging else { return }
        model.move(dragging, before: target)
    }

    func performDrop(info: DropInfo) -> Bool {
        model.dragging = nil
        return true
    }
}

private struct TaskButton: View {
    let window: TaskWindow
    @ObservedObject var model: BarModel
    /// The entry this button belongs to, which is what a drag carries and a drop reports.
    let key: String
    /// Set when the application is pinned: the button is drawn in the pin colour.
    let tint: Color?
    @ObservedObject private var settings = Settings.shared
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
                    .opacity(window.isMinimized ? 0.55 : 1)
            }
            if settings.showTitles {
                Text(window.title)
                    .font(.system(size: 11, weight: window.isFrontmost ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(window.isMinimized ? .secondary : .primary)
            }
        }
        .padding(.horizontal, settings.showTitles ? 8 : 6)
        // Icon-only buttons are sized to the icon. A max width would let the stack spread them
        // out into wide empty pills, which is not what "just the icons" means.
        .frame(maxWidth: settings.showTitles ? CGFloat(settings.maxButtonWidth) : iconSide + 12,
               alignment: settings.showTitles ? .leading : .center)
        // The pill fills the bar, so what the eye sees is exactly the click target. Leaving it
        // at text height left dead strips above and below it that did nothing when clicked.
        .frame(height: CGFloat(settings.barHeight) - 4)
        .background(RoundedRectangle(cornerRadius: 5).fill(background))
        .contentShape(RoundedRectangle(cornerRadius: 5))
        .onHover { hover.isOver = $0 }
        .onTapGesture {
            window.focus()
            model.refresh()
        }
        .overlay(MiddleClickView { window.close(); model.refresh() })
        .onDrag {
            model.dragging = key
            return NSItemProvider(object: key as NSString)
        }
        .onDrop(of: [.text], delegate: TaskDrop(target: key, model: model))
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
    }

    /// An icon must never outgrow the bar it sits in.
    private var iconSide: CGFloat {
        min(CGFloat(settings.iconSize), CGFloat(settings.barHeight) - 12)
    }

    private var background: Color {
        if let tint { return tint.opacity(window.isFrontmost ? 0.55 : 0.35) }
        if window.isFrontmost { return Color.accentColor.opacity(0.35) }
        return Color.primary.opacity(hover.isOver ? 0.16 : 0.07)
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
                .font(.system(size: 12))
                .foregroundStyle(caffeine.isActive ? Color.accentColor : Color.secondary)
        }
        .padding(.horizontal, 6)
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
    }

    private var helpText: String {
        guard caffeine.isActive else { return "Keep the Mac awake" }
        guard let endsAt = caffeine.endsAt else { return "Awake until you turn it off — click to stop" }
        return "Awake until \(endsAt.formatted(date: .omitted, time: .shortened)) — click to stop"
    }
}
