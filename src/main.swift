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
    /// The Dock is hiding itself for the length of a film: it keeps the strip but stops drawing,
    /// so the bottom of the screen belongs to the video.
    private var isDockHidden = false
    /// Counts fullscreen changes so the delayed work that takes the bar off the screen cannot fire
    /// after the bar is wanted again — a quick in-and-out used to leave the bar invisible.
    private var fullscreenGeneration = 0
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
        // A fade that was cut short by a quick fullscreen toggle would otherwise leave the bar
        // semi-transparent for good.
        panel.alphaValue = 1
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
                self?.model.stripHeight = nil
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
            self.model.stripHeight = Geometry.heightOverride
            self.relayout()
            // A strip that lands after the film started still has to be accounted for.
            self.updateFullscreen()
            completion?()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Leave the Dock as we found it, whatever the setting says at this point.
        dockSpace.restoreSynchronously()
    }

    // MARK: fullscreen

    /// Watches for a window filling the display. Native fullscreen changes Space and posts a
    /// notification, but a browser's video fullscreen is only a window resize, so the window
    /// server has to be asked. That round trip measures 1.4-2.3 ms, and every tick pays it: at
    /// 1 s the cost sat inside the noise of the existing poll, at 0.4 s it measured 0.6% of a core.
    /// 0.3 s is what makes the bar leave the moment a film fills the screen; measured here, a
    /// minute of running at 0.3 s cost the same 1.5% of a core as 0.5 s did, so the extra scans
    /// are cheaper than the poll they ride on.
    private func startFullscreenWatch() {
        let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in self?.updateFullscreen() }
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
        guard covered != isFullscreenHidden else { return }
        isFullscreenHidden = covered
        fullscreenGeneration &+= 1
        let generation = fullscreenGeneration

        if covered {
            // Out of the way entirely: an auto-hidden bar would otherwise leave its hot edge on
            // the film's bottom edge. The Dock goes with it — it draws one window level above the
            // film and would otherwise leave its icons along the bottom of the picture.
            pendingHide?.cancel()
            model.isPaused = true
            // The Dock restart comes first, and the bar stays opaque over the strip until the
            // fresh Dock has slid away: for about a tenth of a second it shows itself with all its
            // icons before the auto-hide takes over, which would otherwise land straight on the
            // film. Measured: the flash starts ~0.08 s after the kill and lasts ~0.15 s.
            hideDockForFullscreen()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self, weak panel] in
                guard let self, let panel, self.fullscreenGeneration == generation else { return }
                self.fade(panel, to: 0) {
                    guard self.fullscreenGeneration == generation else { return }
                    panel.orderOut(nil)
                    panel.alphaValue = 1
                }
            }
        } else {
            showDockAfterFullscreen()
            if isShown {
                // Snapped back in rather than faded: a window fading up from zero shows its own
                // backing for a frame, and next to a film that frame is a dark band.
                panel.alphaValue = 1
                show()
            } else if let screen {
                // Still auto-hidden: put the hot edge back where the pointer can find it.
                panel.alphaValue = 1
                panel.setFrame(Geometry.hiddenFrame(on: screen), display: false)
                panel.orderFrontRegardless()
            }
        }
    }

    /// The strip the bar borrowed is not the problem — macOS keeps reserving it after the Dock
    /// stops drawing — the row of Dock icons is. So the Dock is told to hide itself for the length
    /// of the film, which it does with one restart, and the bar leaves the strip alone.
    private func hideDockForFullscreen() {
        guard settings.reserveSpace, dockSpace.isSquatting, dockSpace.savedAutohide,
              !isDockHidden else { return }
        isDockHidden = true
        setDockHidden(true)
    }

    private func showDockAfterFullscreen() {
        guard isDockHidden else { return }
        isDockHidden = false
        // Turning the reservation off during a film already put the user's own Dock settings
        // back; writing them again here would overwrite them with the squat's.
        guard settings.reserveSpace, dockSpace.isSquatting else { return }
        setDockHidden(false)
    }

    /// A snap in the corner of the eye reads as a glitch; a short fade reads as a transition.
    private func fade(_ panel: NSPanel, to alpha: CGFloat, then work: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.allowsImplicitAnimation = true
            panel.animator().alphaValue = alpha
        } completionHandler: {
            work?()
        }
    }

    /// Restarting the Dock shells out and blocks for tens of milliseconds. On the main thread that
    /// freezes whatever the bar is drawing at that moment — the first frame after a film used to
    /// come out as a black rectangle.
    private func setDockHidden(_ hidden: Bool) {
        let dockSpace = self.dockSpace
        DispatchQueue.global(qos: .userInitiated).async {
            dockSpace.setDockHidden(hidden)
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
