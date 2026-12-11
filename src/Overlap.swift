import AppKit

/// Whether a window is sitting on the bar.
///
/// macOS reserves no space for a bar: a window zoomed with a double-click on its title bar, or
/// dragged down, simply runs underneath it. Where the window cannot be made to stop short of the
/// bar — every display that is not the one the Dock reserves space on — the bar is what has to
/// give way, so it steps aside while a window overlaps it and comes back when none does.
enum Overlap {
    /// The strip the bar occupies at the bottom of a screen.
    static func strip(on screen: CGRect, barHeight: CGFloat) -> CGRect {
        CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: barHeight)
    }

    static func touches(_ window: CGRect, screen: CGRect, barHeight: CGFloat) -> Bool {
        window.intersects(strip(on: screen, barHeight: barHeight))
    }

    /// Accessibility reports a window's top-left corner in a space that starts at the top-left of
    /// the primary display and grows downwards; the bar is laid out in Cocoa's bottom-left space.
    static func cocoaRect(_ frame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    static func anyWindow(_ windows: [TaskWindow], on screen: NSScreen, barHeight: CGFloat) -> Bool {
        guard barHeight > 0 else { return false }
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        return windows.contains { window in
            guard !window.isMinimized, let frame = window.frame else { return false }
            let cocoa = cocoaRect(frame, primaryHeight: primaryHeight)
            // Ignore windows that belong to another display entirely.
            guard screen.frame.intersects(cocoa) else { return false }
            return touches(cocoa, screen: screen.frame, barHeight: barHeight)
        }
    }
}
