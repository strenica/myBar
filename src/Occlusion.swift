import AppKit

/// Whether something is drawn where the bar would be.
///
/// The bar is a strip at the bottom edge, and only the Dock can keep windows off such a strip:
/// a third-party app has no way to reserve screen space. So the bar cannot push windows aside,
/// and instead it stands down whenever a window reaches into the strip it occupies. That covers
/// every case the user cares about with one rule — a fullscreen Space, a browser's video
/// fullscreen (which is only a window resize, with no Space of its own), and a window zoomed
/// with a double-click on a display where nothing is reserved.
///
/// Nothing in the public API reports what a window covers, so the window server is asked.
enum Occlusion {
    /// Slack in points, so a window drawn a hair inside the strip still counts.
    static let tolerance: CGFloat = 2

    /// Dock and the window server keep windows of their own; they are the system talking about
    /// itself, not an application covering the bar.
    private static let systemOwners: Set<String> = [
        "Dock", "Window Server", "WindowManager", "Control Center", "Notification Center"
    ]

    /// A window's rectangle in Cocoa's coordinates, for every window that could cover the bar.
    ///
    /// The window server measures y downwards from the top of the main display, so the
    /// conversion needs that display's height. It is picked by its zero origin rather than taken
    /// from `NSScreen.main`, which during a fullscreen Space is that Space's phantom screen.
    static func candidateWindows() -> [CGRect] {
        guard let raw = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return [] }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let reference = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        let referenceMaxY = reference?.frame.maxY ?? 0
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

            result.append(CGRect(x: x, y: referenceMaxY - y - height, width: width, height: height))
        }
        return result
    }

    /// The rule itself, kept free of screens and window lists so it can be tested.
    ///
    /// A window whose bottom edge stops at the top of the strip leaves the bar alone — that is a
    /// zoom on a display where the Dock still reserves the strip. Anything that reaches deeper
    /// than `tolerance` into it takes the bar off the screen, whether or not the window is
    /// technically fullscreen.
    static func occludes(_ strip: CGRect, windows: [CGRect]) -> Bool {
        windows.contains { window in
            window.minX < strip.maxX - tolerance
                && window.maxX > strip.minX + tolerance
                && window.minY < strip.maxY - tolerance
                && window.maxY > strip.minY + tolerance
        }
    }

    static func occludes(_ strip: CGRect) -> Bool {
        occludes(strip, windows: candidateWindows())
    }
}
