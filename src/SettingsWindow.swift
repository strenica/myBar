import AppKit
import SwiftUI

/// One settings window for the whole app. An accessory app has no menu bar to hang a
/// preferences command on, so the bar opens this itself.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()

    // Matches the frame SettingsView asks for; the hosting view would resize the window to it
    // anyway, so leaving a different number here only misleads.
    private static let size = NSSize(width: 460, height: 490)

    private init() {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "myBar Settings"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView())
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("myBar does not load windows from a nib")
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Hand focus back rather than leaving myBar active with no windows of interest.
        NSApp.deactivate()
    }
}
