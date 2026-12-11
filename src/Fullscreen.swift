import AppKit

/// Whether an application is filling a display.
///
/// Nothing in the public API reports the kind of Space the user is on, and a browser's video
/// fullscreen does not even create a fullscreen Space — it just resizes its window over the
/// whole screen. What both cases do produce is a layer-0 window the size of the display, which
/// can be read from the window server. The bar itself sits a few points *above* such a window,
/// so without this check it draws over the film.
enum Fullscreen {
    /// Slack in points, so a window drawn a hair inside the display still counts.
    static let tolerance: CGFloat = 2

    /// Dock and the window server keep full-screen layer-0 windows of their own; they are the
    /// system talking about itself, not an application going full screen.
    private static let systemOwners: Set<String> = [
        "Dock", "Window Server", "WindowManager", "Control Center", "Notification Center"
    ]

    /// Bounds of every on-screen window that fills a display, in Cocoa coordinates.
    static func coveringWindows() -> [CGRect] {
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

    static func isCovered(_ screen: NSScreen) -> Bool {
        // Without a strip reserved for the menu bar, a merely zoomed window also fills the display
        // and nothing can tell the two apart. That is the state of any display that does not own
        // the menu bar, and of every display when the menu bar hides itself. A bar that never
        // hides is the smaller mistake than one that vanishes and cannot be summoned back, so the
        // feature stands down there and `Overlap` takes over: it only parks the bar at its hot
        // edge instead of removing it.
        guard screen.visibleFrame.maxY < screen.frame.maxY - 1 else { return false }
        return coveringWindows().contains { covers($0, screen.frame) }
    }

    /// The rule itself, kept free of screens and window lists so it can be tested.
    static func covers(_ window: CGRect, _ screen: CGRect) -> Bool {
        abs(window.minX - screen.minX) <= tolerance
            && abs(window.maxX - screen.maxX) <= tolerance
            && abs(window.minY - screen.minY) <= tolerance
            && abs(window.maxY - screen.maxY) <= tolerance
    }
}
