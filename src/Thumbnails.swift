import AppKit
import ScreenCaptureKit

/// The preview shown above the bar while the pointer rests on a task button.
///
/// A picture is the only part of this that needs Screen Recording, so a picture is the only part that
/// waits for it: the panel opens on the title alone, and fills in with the window when the capture
/// answers. Without the permission the preview still says which window the button belongs to, which is
/// most of what it is for, and nothing looks broken.
final class Thumbnails {
    static let shared = Thumbnails()

    /// Where the bar is, in screen coordinates, supplied by whichever panel is on screen.
    ///
    /// The card is placed against the bar rather than against a screen. Asking the screen was the
    /// first cut and it was wrong: on a full-screen Space the screen list holds only the space's
    /// phantom, none of the entries has a zero origin, and the card landed 150 pt below the bottom of
    /// the display — measured in the window server as `y=870` on a 956 pt screen, 238 pt tall, so a
    /// sliver showed above the bar. The bar's own frame cannot be wrong about where the bar is.
    var barFrame: (() -> CGRect?)?

    private var panel: PreviewPanel?
    private var scheduled: DispatchWorkItem?
    private var capture: Task<Void, Never>?

    /// The pointer arrived on a button: show its window after the delay the user picked.
    func hover(_ window: TaskWindow, after delay: TimeInterval) {
        cancel()
        guard Settings.shared.showThumbnails else { return }
        let work = DispatchWorkItem { [weak self] in self?.show(window) }
        scheduled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The pointer left: no preview, and no capture that is still on its way.
    func leave() {
        cancel()
    }

    /// The button disappeared under the pointer because the bar changed: same thing.
    func cancel() {
        scheduled?.cancel()
        scheduled = nil
        capture?.cancel()
        capture = nil
        panel?.orderOut(nil)
        panel?.forgetPicture()
    }

    private func show(_ window: TaskWindow) {
        let panel = panel ?? PreviewPanel()
        self.panel = panel
        panel.update(window: window, image: nil)
        panel.place(near: NSEvent.mouseLocation,
                    bar: barFrame?() ?? CGRect(x: 0, y: 0, width: 1440, height: Geometry.barHeight))
        panel.orderFrontRegardless()

        capture = Task { [weak self] in
            let image = await Self.capture(window)
            guard let image, !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                panel.update(window: window, image: image)
                // The picture makes the card taller, and `setContentSize` keeps the window's top edge
                // where it was — so growing from 46 pt to 238 pushed the bottom 152 pt below the
                // screen, which is what "it renders in the wrong place" was. Placing it again after
                // the resize puts the bottom back where it belongs: just above the bar.
                panel.place(near: NSEvent.mouseLocation,
                            bar: self.barFrame?() ?? CGRect(x: 0, y: 0, width: 1440, height: Geometry.barHeight))
            }
        }
    }

    /// One frame of one window, through ScreenCaptureKit — the only supported way to ask for it since
    /// `CGWindowListCreateImage` was obsoleted in macOS 15.
    private static func capture(_ window: TaskWindow) async -> CGImage? {
        // Read now, not from the poll: the pick below pairs this frame with the window server's, and a
        // frame up to a poll plus the hover delay old is how the card showed the wrong window's picture
        // when two windows of an application had swapped places. One batched call, not two.
        guard let frame = AX.frame(of: window.element) else { return nil }
        do {
            guard !Task.isCancelled else { return nil }
            // `onScreenWindowsOnly: false` on purpose: a minimized window is not on screen, and with
            // the flag on it was simply missing from the list — the card fell back to the title for
            // every minimized window. With it off, macOS rasterizes the window anyway, so a minimized
            // window gets a picture too. Measured on a minimized TextEdit: 320x46 (title only) before,
            // 320x238 with the picture after.
            guard !Task.isCancelled else { return nil }
            let content = try await SCShareableContent.excludingDesktopWindows(true,
                                                                              onScreenWindowsOnly: false)
            // Only this application's windows: the list holds every window on the system, and the pick
            // throws all of them away on its first line.
            let mine = content.windows.filter { $0.owningApplication?.processID == window.pid }
            let candidates = mine.map {
                ThumbnailCandidate(id: $0.windowID, pid: window.pid, frame: $0.frame,
                                   title: $0.title ?? "")
            }
            guard let id = ThumbnailPick.pick(pid: window.pid, frame: frame, title: window.title,
                                              among: candidates),
                  let target = mine.first(where: { $0.windowID == id })
            else { return nil }

            guard !Task.isCancelled else { return nil }
            let filter = SCContentFilter(desktopIndependentWindow: target)
            let config = SCStreamConfiguration()
            // The card shows the picture at 320x200 pt. Capturing at the window's own size — 2940x1912
            // for a maximised window on a 2x display — meant a 21 MB buffer, resampled down on every
            // draw, for pixels that were never displayed. A cap at the card's size keeps the aspect so
            // the card's own `scaleProportionallyUpOrDown` fits it exactly as before.
            let scale = await MainActor.run { NSScreen.main?.backingScaleFactor ?? 2 }
            let fit = min(1, min(Card.width / max(1, target.frame.width),
                                 Card.imageHeight / max(1, target.frame.height)))
            config.width = max(1, Int((target.frame.width * fit * scale).rounded()))
            config.height = max(1, Int((target.frame.height * fit * scale).rounded()))
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            // Denied, or the window went away between the pick and the capture. The title stays.
            return nil
        }
    }
}

/// The floating panel itself: a rounded card with the picture and the window's title.
/// The card's size, in points. Its own type so the capture, which runs off the main actor, can size
/// the picture to what is actually shown without touching the panel.
private enum Card {
    static let width: CGFloat = 320
    static let imageHeight: CGFloat = 200
    static let titleHeight: CGFloat = 26
}

private final class PreviewPanel: NSPanel {

    private let box = NSVisualEffectView()
    private let picture = NSImageView()
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Card.width, height: 60),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        ignoresMouseEvents = true
        isMovable = false
        animationBehavior = .none

        box.material = .hudWindow
        box.blendingMode = .behindWindow
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = 10
        box.layer?.masksToBounds = true

        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.wantsLayer = true

        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle

        box.addSubview(picture)
        box.addSubview(label)
        contentView = box
    }

    /// Title always, picture when there is one.
    func update(window: TaskWindow, image: CGImage?) {
        let title = window.title.isEmpty ? window.appName : window.title
        label.stringValue = title
        picture.image = image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        picture.isHidden = image == nil

        let height = image == nil ? Card.titleHeight + 20
                                  : Card.imageHeight + Card.titleHeight + 12
        setContentSize(NSSize(width: Card.width, height: height))
        picture.frame = NSRect(x: 0, y: image == nil ? 0 : Card.titleHeight + 8,
                               width: Card.width,
                               height: image == nil ? 0 : Card.imageHeight)
        label.frame = NSRect(x: 8, y: 6, width: Card.width - 16, height: 16)
    }

    /// Drop the last frame. `orderOut` keeps the window and everything it holds, so the capture stayed
    /// resident until some later hover replaced it — a full window's worth of pixels held for a card
    /// nobody is looking at.
    func forgetPicture() {
        picture.image = nil
        label.stringValue = ""
    }

    /// Above the bar, centred on the pointer, and never off the edge of any display.
    func place(near point: CGPoint, bar: CGRect) {
        let size = frame.size
        let margin: CGFloat = 8
        // The displays as one rectangle: a Space's phantom screen has a negative origin, and only the
        // union stays sane whichever of them `NSScreen` happens to be advertising.
        let displays = NSScreen.screens.map(\.frame).reduce(bar) { $0.union($1) }

        var x = point.x - size.width / 2
        x = min(max(x, bar.minX + margin), bar.maxX - size.width - margin)
        var y = bar.maxY + margin
        // A card taller than the room above the bar still has to start on a display.
        y = min(y, displays.maxY - size.height - margin)
        setFrameOrigin(NSPoint(x: x, y: y))
    }
}

