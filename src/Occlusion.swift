import AppKit

/// How the bar behaves when a window is drawn where it sits.
enum CoverMode: String, CaseIterable, Identifiable {
    /// Come off the screen while anything reaches into the strip.
    case stepAside
    /// Stay put and let the window slide underneath. Only something that fills the whole display —
    /// a fullscreen Space, a browser's video fullscreen — still takes the bar away.
    case stayOnTop

    var id: String { rawValue }
}

/// Whether something is drawn where the bar would be.
///
/// The bar is a strip at the bottom edge, and only the Dock can keep windows off such a strip:
/// a third-party app has no way to reserve screen space. So the bar cannot push windows aside.
/// What it does instead is the `CoverMode`: stand down, or draw over the window. Standing down is
/// right for a film; drawing over it is right for a window someone slid down over the bar.
///
/// Nothing in the public API reports what a window covers, so the window server is asked.
enum Occlusion {
    /// Slack in points, so a window drawn a hair inside the strip still counts.
    static let tolerance: CGFloat = 2

    /// The highest layer an application's own window can sit at. A fullscreen window across the
    /// menu bar's strip is at 26 — one above the bar itself — so the scan goes up to there.
    private static let highestApplicationLayer = 26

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
    static func candidateWindows() -> [CGRect] { appWindows(includeTransparent: false) }

    /// Whether an application holds the top of the display: a native fullscreen Space, or a video
    /// fullscreen. Transparent windows count, because a fullscreen Space leaves only that trace —
    /// an invisible window (alpha 0, layer 26) across the menu bar's strip, where no window may sit
    /// otherwise. A window that merely fills the work area stops below the strip.
    static func takesTopStrip(display: CGRect) -> Bool {
        appWindows(includeTransparent: true).contains { reachesTopOfDisplay($0, display: display) }
    }

    /// App windows in Cocoa coordinates. Transparent ones are excluded unless asked for: they are
    /// not drawn, but they still say where an application thinks it is.
    private static func appWindows(includeTransparent: Bool) -> [CGRect] {
        guard let raw = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return [] }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let reference = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        let referenceMaxY = reference?.frame.maxY ?? 0
        var result: [CGRect] = []

        for info in raw {
            // Up to the bar's own level: an application that goes fullscreen puts a window across
            // the menu bar's strip at layer 26, and that is how a fullscreen Space is told apart
            // from a window that merely fills the work area.
            let layer = info[kCGWindowLayer as String] as? Int ?? -1
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard layer >= 0, layer <= highestApplicationLayer,
                  includeTransparent || alpha > 0.01,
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
    /// Whether an application has taken the top of the display, which is what fullscreen looks like
    /// from outside: a video fullscreen is one window across the whole screen, and a native
    /// fullscreen Space puts a window across the menu bar's strip where no window may otherwise go.
    /// A window that merely fills the work area — the green button, edge tiling — stops below that
    /// strip, and is not fullscreen as far as the bar is concerned.
    static func reachesTopOfDisplay(_ window: CGRect, display: CGRect) -> Bool {
        window.maxY >= display.maxY - tolerance
            && window.width >= display.width - tolerance
    }

    /// Whether the bar has to leave the screen, by the mode the user chose.
    static func takesBarAway(_ strip: CGRect,
                             windows: [CGRect],
                             fullscreen: Bool,
                             mode: CoverMode) -> Bool {
        switch mode {
        case .stepAside:
            return occludes(strip, windows: windows)
        case .stayOnTop:
            return fullscreen
        }
    }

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
