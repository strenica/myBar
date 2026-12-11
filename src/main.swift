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
    /// Parked off screen because an application is filling the display, so the bar must not
    /// cover it. Separate from `isShown`, which records whether the bar is meant to be visible.
    private var isFullscreenHidden = false
    /// The Dock has its strip back while an application fills the display, so the bottom of the
    /// film is free: with its own settings the Dock hides itself and reserves nothing.
    private var isStripLoaned = false
    /// One Dock reboot at a time; the transition takes seconds and the poll keeps ticking.
    private var isStripBusy = false
    private var pendingHide: DispatchWorkItem?
    private var fullscreenTimer: Timer?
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
        startFullscreenWatch()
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

        settings.$hideInFullscreen
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in self?.updateFullscreen() }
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
        pendingHide?.cancel()
        isShown = true
        // A fullscreen window owns the screen; `updateFullscreen` brings the bar back when it
        // is gone.
        guard !isFullscreenHidden, let panel, let screen = panel.screen ?? NSScreen.main else { return }
        panel.setFrame(Geometry.shownFrame(on: screen), display: true)
        panel.orderFrontRegardless()
        model.isPaused = false
        model.refresh()
    }

    private func hide() {
        guard settings.autoHide, !isFullscreenHidden,
              let panel, let screen = panel.screen ?? NSScreen.main else { return }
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
            guard let self, !self.isFullscreenHidden, let panel = self.panel else { return }
            if !panel.frame.contains(NSEvent.mouseLocation) { self.hide() }
        }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Takes the Dock's reserved strip when the user asked for it, and gives the Dock back its
    /// own settings otherwise. The granted strip, not the requested height, decides how tall the
    /// bar is: it is what macOS actually took away from every other window.
    private func applyBottomReservation(completion: (() -> Void)? = nil) {
        guard settings.reserveSpace else {
            dockSpace.restore { [weak self] in
                Geometry.heightOverride = nil
                self?.relayout()
                // Owning the strip or not decides what a fullscreen app leaves behind.
                self?.updateFullscreen()
                completion?()
            }
            return
        }
        let requested = CGFloat(settings.barHeight)
        dockSpace.apply(barHeight: requested, on: panel?.screen ?? NSScreen.main) { [weak self] strip in
            guard let self else { return }
            Geometry.heightOverride = strip > 0 ? strip : nil
            self.relayout()
            // The strip can arrive while a film is already fullscreen; the bar has to cover it.
            self.updateFullscreen()
            completion?()
        }
    }

    /// Hands the Dock its strip back while an application fills the display, and takes it again
    /// afterwards.
    ///
    /// Covering the strip was the first answer and it is the wrong one: the film's window already
    /// reaches the bottom of the display, so anything drawn there sits on the picture. With its
    /// own settings back the Dock hides itself and reserves nothing, which leaves the bottom of a
    /// fullscreen film empty. The strip only exists because the bar borrowed it, so it goes away
    /// exactly while it is not wanted.
    private func lendStripIfNeeded(covered: Bool) {
        guard settings.reserveSpace, !isStripBusy else { return }
        if covered, !isStripLoaned, dockSpace.isSquatting, dockSpace.savedAutohide {
            isStripBusy = true
            dockSpace.restore { [weak self] in
                guard let self else { return }
                Geometry.heightOverride = nil
                self.isStripLoaned = true
                self.isStripBusy = false
                self.relayout()
                self.updateFullscreen()
            }
        } else if !covered, isStripLoaned {
            isStripBusy = true
            isStripLoaned = false
            applyBottomReservation { [weak self] in self?.isStripBusy = false }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Leave the Dock as we found it, whatever the setting says at this point.
        dockSpace.restoreSynchronously()
    }

    // MARK: fullscreen

    /// Watches for a window filling the display. Native fullscreen changes Space and posts a
    /// notification, but a browser's video fullscreen is only a window resize, so the window
    /// server has to be asked. That round trip measures 1.4-2.3 ms, and every tick pays it:
    /// 0.4 s cost 0.6% of a core, 1 s is inside the noise of the existing poll. One second is the
    /// compromise — the bar can sit over the first second of a film, and the Space and
    /// app-activation notifications below cover the native case instantly.
    private func startFullscreenWatch() {
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.updateFullscreen() }
        RunLoop.main.add(timer, forMode: .common)
        fullscreenTimer = timer

        // Latency only: a native fullscreen Space and an app switch both change what covers the
        // screen, and waiting up to a second for that looks like the bar lagging.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.updateFullscreen()
            }
        }
        // Launching while something is already full screen must not flash the bar on top of it.
        updateFullscreen()
    }

    private func updateFullscreen() {
        guard let panel else { return }
        // Nothing to do while the feature is off, and no scan either: it is a few milliseconds
        // of window-server traffic per second that a user who turned it off should not pay.
        guard settings.hideInFullscreen || isFullscreenHidden else { return }

        let screen = panel.screen ?? NSScreen.main
        let covered = settings.hideInFullscreen && screen.map(Fullscreen.isFullscreen) == true
        // The strip is only there because the bar borrowed it, and it is in the way of a film: the
        // window reaches the bottom of the display, so whatever is drawn there sits on the picture.
        // It is handed back below, but the Dock takes a few seconds to come up with its own
        // settings, so the strip stays covered until it is really gone.
        let band = covered && Geometry.heightOverride != nil
        let changed = covered != isFullscreenHidden || band != model.isFullscreen
        isFullscreenHidden = covered
        if model.isFullscreen != band { model.isFullscreen = band }
        lendStripIfNeeded(covered: covered)

        // Runs on every tick, not just on a change: the strip can arrive after the film started,
        // and then the bar has to take it back.
        if band, let screen {
            pendingHide?.cancel()
            model.isPaused = true
            panel.ignoresMouseEvents = true
            let frame = Geometry.shownFrame(on: screen)
            if panel.frame != frame { panel.setFrame(frame, display: false) }
            if !panel.isVisible { panel.orderFrontRegardless() }
            return
        }

        guard changed else { return }
        panel.ignoresMouseEvents = false
        if covered {
            // Out of the way entirely: an auto-hidden bar would otherwise leave its hot edge on
            // the film's bottom edge.
            pendingHide?.cancel()
            model.isPaused = true
            panel.orderOut(nil)
        } else if isShown {
            show()
        } else if let screen {
            // Still auto-hidden: put the hot edge back where the pointer can find it.
            panel.setFrame(Geometry.hiddenFrame(on: screen), display: false)
            panel.orderFrontRegardless()
        }
    }

    /// Re-applies the current frame, for a height change or a display change.
    private func relayout() {
        guard !isFullscreenHidden, let panel, let screen = panel.screen ?? NSScreen.main else { return }
        panel.setFrame(isShown ? Geometry.shownFrame(on: screen) : Geometry.hiddenFrame(on: screen), display: true)
    }

    @objc private func screenParametersChanged() {
        relayout()
    }
}
