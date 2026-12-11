import AppKit
import SwiftUI

if CommandLine.arguments.contains("--dump") {
    let report = TaskWindow.dump()
    print(report)
    // Accessibility trust belongs to the app that owns it, so `open --args --dump` plus
    // MYBAR_DUMP is the only way to dump the list the way the running bar sees it.
    if let path = ProcessInfo.processInfo.environment["MYBAR_DUMP"] {
        try? report.write(toFile: path, atomically: true, encoding: .utf8)
    }
    exit(0)
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = BarModel()
    private var panel: TaskPanel?
    private var isShown = false
    private var pendingHide: DispatchWorkItem?
    private let autoHide = !CommandLine.arguments.contains("--always-visible")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildPanel()
        if !AX.trusted { AX.requestTrust() }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // Show first, hide later: a bar that auto-hides before the user has ever seen it is
        // indistinguishable from an app that failed to launch.
        show()
        if autoHide { scheduleHide(after: 2.5) }
    }

    // MARK: panel

    private func buildPanel() {
        guard let screen = NSScreen.main else { return }
        let panel = TaskPanel(contentRect: Geometry.shownFrame(on: screen))

        let container = BarContainerView()
        let hosting = NSHostingView(rootView: BarView(model: model))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        container.onEnter = { [weak self] in self?.show() }
        container.onExit = { [weak self] in self?.scheduleHide(after: 0.25) }

        panel.contentView = container
        panel.setFrame(Geometry.hiddenFrame(on: screen), display: false)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private func show() {
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        pendingHide?.cancel()
        isShown = true
        panel.setFrame(Geometry.shownFrame(on: screen), display: true)
        panel.orderFrontRegardless()
        model.refresh()
    }

    private func hide() {
        guard let panel, autoHide, let screen = panel.screen ?? NSScreen.main else { return }
        isShown = false
        panel.setFrame(Geometry.hiddenFrame(on: screen), display: false)
    }

    /// Grace period before hiding, so sliding the pointer from the hot edge up into the bar
    /// does not flicker it away.
    private func scheduleHide(after delay: TimeInterval) {
        guard autoHide else { return }
        pendingHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel else { return }
            if !panel.frame.contains(NSEvent.mouseLocation) { self.hide() }
        }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    @objc private func screenParametersChanged() {
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        panel.setFrame(isShown ? Geometry.shownFrame(on: screen) : Geometry.hiddenFrame(on: screen), display: true)
    }
}
