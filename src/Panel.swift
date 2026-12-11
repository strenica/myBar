import AppKit
import SwiftUI

/// A non-activating, always-present strip. `canBecomeKey == false` is what lets a click
/// on a task button stay a click on a task button instead of activating myBar itself.
final class TaskPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        hasShadow = false
        animationBehavior = .none
        backgroundColor = .clear
        isOpaque = false
        // Above normal windows and the Dock (layer 20), on every Space, and over fullscreen apps.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }
}

/// Owns the tracking area that drives show/hide.
///
/// A tracking area is used rather than `NSEvent.addGlobalMonitorForEvents` because global
/// monitors are silently dead until the app is granted Accessibility, which would leave the
/// bar stuck hidden on first launch.
final class BarContainerView: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
}

enum Geometry {
    /// Set while myBar holds the Dock's reserved strip: the strip decides the height, because
    /// that is the space macOS actually took away from every other window.
    static var heightOverride: CGFloat?

    static var barHeight: CGFloat {
        if let heightOverride { return heightOverride }
        return CGFloat(Settings.shared.barHeight)
    }

    static func shownFrame(on screen: NSScreen) -> NSRect {
        NSRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: barHeight)
    }

    /// One point of the bar stays on screen while hidden: that sliver is the hot edge that
    /// the tracking area watches, so summoning the bar needs no permission at all.
    static func hiddenFrame(on screen: NSScreen) -> NSRect {
        NSRect(x: screen.frame.minX, y: screen.frame.minY - barHeight + 1, width: screen.frame.width, height: barHeight)
    }
}
