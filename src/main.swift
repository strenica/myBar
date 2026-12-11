import AppKit
import Combine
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
    private var cancellables = Set<AnyCancellable>()
    private let settings = Settings.shared
    private let dockSpace = DockSpace.shared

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

        show()
        applyBottomReservation()
        // The subscription below skips its first value, so the launch-time hide has to be
        // requested here or an auto-hiding bar would stay visible until the pointer left it.
        if settings.autoHide { scheduleHide(after: 2.5) }

        // Turning auto-hide off must bring a hidden bar back immediately, rather than leaving
        // the panel parked off-screen until the pointer finds the hot edge.
        settings.$autoHide
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    self.scheduleHide(after: 2.5)
                } else {
                    self.show()
                }
            }
            .store(in: &cancellables)

        // A height change re-measures the Dock strip it buys.
        settings.$barHeight
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in self?.applyBottomReservation() }
            .store(in: &cancellables)

        settings.$reserveSpace
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in self?.applyBottomReservation() }
            .store(in: &cancellables)

        // Ordering lives in the model, so flipping it needs a refresh rather than a redraw.
        settings.$keepOrder
            .dropFirst()
            .sink { [weak self] _ in self?.model.refresh() }
            .store(in: &cancellables)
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
        model.isPaused = false
        model.refresh()
    }

    private func hide() {
        guard settings.autoHide, let panel, let screen = panel.screen ?? NSScreen.main else { return }
        isShown = false
        model.isPaused = true
        panel.setFrame(Geometry.hiddenFrame(on: screen), display: false)
    }

    /// Grace period before hiding, so sliding the pointer from the hot edge up into the bar
    /// does not flicker it away.
    private func scheduleHide(after delay: TimeInterval) {
        guard settings.autoHide else { return }
        pendingHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel else { return }
            if !panel.frame.contains(NSEvent.mouseLocation) { self.hide() }
        }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Takes the Dock's reserved strip when the user asked for it, and gives the Dock back its
    /// own settings otherwise. The granted strip, not the requested height, decides how tall the
    /// bar is: it is what macOS actually took away from every other window.
    private func applyBottomReservation() {
        guard settings.reserveSpace else {
            dockSpace.restore { [weak self] in
                Geometry.heightOverride = nil
                self?.relayout()
            }
            return
        }
        let requested = CGFloat(settings.barHeight)
        dockSpace.apply(barHeight: requested) { [weak self] strip in
            guard let self else { return }
            Geometry.heightOverride = strip > 0 ? strip : nil
            self.relayout()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Leave the Dock as we found it, whatever the setting says at this point.
        dockSpace.restoreSynchronously()
    }

    /// Re-applies the current frame, for a height change or a display change.
    private func relayout() {
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        panel.setFrame(isShown ? Geometry.shownFrame(on: screen) : Geometry.hiddenFrame(on: screen), display: true)
    }

    @objc private func screenParametersChanged() {
        relayout()
    }
}
