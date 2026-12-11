import AppKit
import SwiftUI

struct BarView: View {
    @ObservedObject var model: BarModel
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        HStack(spacing: 4) {
            if model.trusted {
                ForEach(model.windows) { window in
                    TaskButton(window: window, model: model)
                }
                if model.windows.isEmpty {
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
        // An application owns the display: nothing of the bar is drawn.
        .opacity(model.isFullscreen ? 0 : 1)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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
                    Toggle("Hide in fullscreen", isOn: $settings.hideInFullscreen)
                    Divider()
                    Button("Quit myBar") { NSApp.terminate(nil) }
                }
        }
        .background {
            if model.isFullscreen {
                // Covering the bottom of a film for the few seconds it takes to hand the Dock its
                // strip back, when its icons would otherwise sit on the picture. Black, because on
                // a film that reads as letterboxing where a band of window colour reads as a bar.
                Rectangle().fill(.black)
            } else if Geometry.heightOverride == nil {
                Rectangle().fill(.ultraThinMaterial)
            } else {
                // Squatting in the Dock's strip puts the Dock one window level below the bar; a
                // translucent bar would show its icons through the blur.
                Rectangle().fill(Color(nsColor: .windowBackgroundColor))
            }
        }
        .overlay(alignment: .top) {
            Rectangle().fill(.separator).frame(height: 1).opacity(model.isFullscreen ? 0 : 1)
        }
    }
}

private struct TaskButton: View {
    let window: TaskWindow
    @ObservedObject var model: BarModel
    @ObservedObject private var settings = Settings.shared
    @State private var hovering = false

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
        .onHover { hovering = $0 }
        .onTapGesture {
            window.focus()
            model.refresh()
        }
        .overlay(MiddleClickView { window.close(); model.refresh() })
        .contextMenu {
            Button("Minimize") { window.minimize(); model.refresh() }
            Button("Close") { window.close(); model.refresh() }
        }
        .help("\(window.appName) — \(window.title)")
    }

    /// An icon must never outgrow the bar it sits in.
    private var iconSide: CGFloat {
        min(CGFloat(settings.iconSize), CGFloat(settings.barHeight) - 12)
    }

    private var background: Color {
        if window.isFrontmost { return Color.accentColor.opacity(0.35) }
        return Color.primary.opacity(hovering ? 0.16 : 0.07)
    }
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
