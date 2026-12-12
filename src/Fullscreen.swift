import AppKit

/// Whether an application is filling a display.
///
/// Nothing in the public API reports the kind of Space the user is on, and a browser's video
/// fullscreen does not even create a fullscreen Space — it resizes its window over the display.
/// So the geometry has to answer it, and the reserved strip is what makes that possible: a window
/// zoomed with a double-click stops *at* the strip, while a fullscreen window reaches past it to
/// the bottom of the display. Without a strip both land in the same place, which is why the bar
/// stands down on displays where nothing is reserved.
enum Fullscreen {
    /// Slack in points, so a window drawn a hair inside the display still counts.
    static let tolerance: CGFloat = 2

    /// Dock and the window server keep windows of their own; they are the system talking about
    /// itself, not an application taking the display.
    private static let systemOwners: Set<String> = [
        "Dock", "Window Server", "WindowManager", "Control Center", "Notification Center"
    ]

    /// A window's rectangle in Cocoa's coordinates, for every window that could take a display.
    static func candidateWindows() -> [CGRect] {
        guard let raw = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return [] }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let mainMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        var result: [CGRect] = []

        for info in raw {
            guard info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0.01,
                  (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != ownPID,
                  let owner = info[kCGWindowOwnerName as String] as? String,
                  !systemOwners.contains(owner),
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue
            else { continue }

            // The window server measures y downwards from the top of the main display.
            result.append(CGRect(x: x, y: mainMaxY - y - height, width: width, height: height))
        }
        return result
    }

    static func isFullscreen(_ screen: NSScreen) -> Bool {
        isFullscreen(screen, usable: screen.visibleFrame)
    }

    /// The decision against a usable area supplied by the caller.
    ///
    /// `visibleFrame` is not always the right yardstick: myBar itself removes the bottom strip
    /// while a film is playing, and a fullscreen Space hides the menu bar. Handing the rectangle in
    /// keeps the caller in charge of what "usable" means, and lets the answer stay put while the
    /// strip is on loan — the first version read the live frame on every tick, so releasing the
    /// strip made a fullscreen window stop looking fullscreen, myBar gave the Dock back, the strip
    /// returned, and the two states took turns restarting the Dock forever.
    static func isFullscreen(_ screen: NSScreen, usable: CGRect) -> Bool {
        let windows = candidateWindows()
        // No menu bar either: that is a fullscreen Space, and the window there fills the whole
        // usable area — measured `1470x923@0,0` against a `1470x923@0,0` usable frame.
        if usable.maxY >= screen.frame.maxY - 1 {
            return windows.contains { covers($0, usable) }
        }
        return windows.contains {
            isFullscreen(window: $0, screenFrame: screen.frame, usable: usable)
        }
    }

    /// The rule itself, kept free of screens and window lists so it can be tested.
    static func isFullscreen(window: CGRect, screenFrame: CGRect, usable: CGRect) -> Bool {
        guard abs(window.minX - screenFrame.minX) <= tolerance,
              abs(window.width - screenFrame.width) <= tolerance,
              // Bottom edge on the bottom of the display, top edge at the top of the usable area.
              abs(window.minY - screenFrame.minY) <= tolerance,
              window.maxY >= usable.maxY - tolerance
        else { return false }

        // Reaching below the usable strip is what a zoom never does. Where there is no strip, only
        // a window covering the whole display counts.
        return window.minY < usable.minY - tolerance || covers(window, screenFrame)
    }

    static func covers(_ window: CGRect, _ screen: CGRect) -> Bool {
        abs(window.minX - screen.minX) <= tolerance
            && abs(window.maxX - screen.maxX) <= tolerance
            && abs(window.minY - screen.minY) <= tolerance
            && abs(window.maxY - screen.maxY) <= tolerance
    }
}
