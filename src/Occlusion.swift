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
    /// itself, not an application covering the bar. The screenshot interface belongs here too: ⌘⇧4
    /// puts a full-display overlay on the screen that would otherwise read as a fullscreen app and
    /// take the bar away for as long as the crosshair is up.
    ///
    /// American spelling: the owners are localised, so "Notification Centre" and "Control Centre" on
    /// this Mac have to match too — see `isSystem`. A full-display Notification Centre panel was
    /// enough to read as fullscreen and take the bar away for good.
    private static let systemOwners: Set<String> = [
        "Dock", "Window Server", "WindowManager", "Control Center", "Notification Center",
        // ⌘⇧4: a full-display overlay at layer 24 that is not an application filling the screen.
        "Screenshot", "screencapture"
    ]

    /// Whether a window belongs to the system rather than to an application covering the bar.
    static func isSystem(_ owner: String) -> Bool {
        systemOwners.contains(owner)
            || systemOwners.contains(owner.replacingOccurrences(of: "Centre", with: "Center"))
    }

    /// A window's rectangle in Cocoa's coordinates, for every window that could cover the bar.
    ///
    /// The window server measures y downwards from the top of the main display, so the
    /// conversion needs that display's height. It is picked by its zero origin rather than taken
    /// from `NSScreen.main`, which during a fullscreen Space is that Space's phantom screen.
    /// What the bar needs from the window server, in one look: the windows that could cover it, and
    /// whether an application holds the top of the display. Each call is a round trip, and the check
    /// runs on a timer, so both answers come out of the same list.
    ///
    /// A transparent window is not drawn, so it is left out of `windows`; but it still says where
    /// an application thinks it is, so it counts for `fullscreen`. A fullscreen Space leaves only
    /// that trace — an invisible window (alpha 0, layer 26) across the menu bar's strip, where no
    /// window may otherwise sit. A window that just fills the work area stops below that strip.
    static func snapshot(display: CGRect) -> (windows: [CGRect], fullscreen: Bool) {
        let look = look(displays: [display])
        return (look.windows, look.fullscreen.first ?? false)
    }

    /// One look at the window server, enough for every bar and for the Space filter.
    ///
    /// The list is the only expensive call in this file, and it was being made once per display per
    /// tick — twice a tick on a Mac with two screens — plus once more by `Spaces.drawn()` on the poll.
    /// The three answers all come from the same copy: the windows that could cover a strip, whether
    /// an application holds the top of each display, and the ids being drawn at all.
    struct Look {
        let windows: [CGRect]
        let fullscreen: [Bool]
        let drawn: Set<CGWindowID>

        /// What a mode that can never step aside gets without asking the window server.
        static func blind(displays: Int) -> Look {
            Look(windows: [], fullscreen: Array(repeating: false, count: displays), drawn: [])
        }
    }

    static func look(displays: [CGRect]) -> Look {
        guard let raw = windowServerList() else { return .blind(displays: displays.count) }
        var drawn: Set<CGWindowID> = []
        drawn.reserveCapacity(raw.count)
        for info in raw {
            if let number = info[kCGWindowNumber as String] as? CGWindowID { drawn.insert(number) }
        }
        let all = appWindowRects(raw)
        return Look(windows: all.filter { $0.alpha > 0.01 }.map(\.rect),
                    fullscreen: displays.map { display in
                        all.contains { reachesTopOfDisplay($0.rect, display: display) }
                    },
                    drawn: drawn)
    }

    /// The window server's own list, in one call.
    static func windowServerList() -> [[String: Any]]? {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                   kCGNullWindowID) as? [[String: Any]]
    }

    /// The applications the window server says are drawing a window right now.
    ///
    /// The second opinion a "quit on the last window" decision needs: Accessibility can answer an
    /// empty window list for an application that has one — seen on a Chromium application while it
    /// was rebuilding its tree — and quitting on that one answer would end an application with its
    /// window still on the screen. Layers up to the highest application one are counted, so an
    /// application that only has something in the menu bar counts as alive too: the question is
    /// whether to end it, and the safe answer is no.
    static func onScreenPIDs() -> Set<pid_t> {
        guard let raw = windowServerList() else { return [] }
        var pids: Set<pid_t> = []
        for info in raw {
            guard let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer <= highestApplicationLayer,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            else { continue }
            pids.insert(pid_t(pid))
        }
        return pids
    }

    /// App windows in Cocoa coordinates, with their opacity.
    private static func appWindowRects(_ raw: [[String: Any]]) -> [(rect: CGRect, alpha: Double)] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let reference = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        let referenceMaxY = reference?.frame.maxY ?? 0
        var result: [(rect: CGRect, alpha: Double)] = []

        for info in raw {
            // Up to the bar's own level: an application that goes fullscreen puts a window across
            // the menu bar's strip at layer 26, and that is how a fullscreen Space is told apart
            // from a window that merely fills the work area.
            let layer = info[kCGWindowLayer as String] as? Int ?? -1
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard layer >= 0, layer <= highestApplicationLayer,
                  (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != ownPID,
                  let owner = info[kCGWindowOwnerName as String] as? String,
                  !isSystem(owner),
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue
            else { continue }

            result.append((CGRect(x: x, y: referenceMaxY - y - height, width: width, height: height), alpha))
        }
        return result
    }

    /// Whether an application has taken the top of *this* display, which is what fullscreen looks
    /// like from outside: a video fullscreen is one window across the whole screen, and a native
    /// fullscreen Space puts a window across the menu bar's strip where no window may otherwise go.
    /// A window that merely fills the work area — the green button, edge tiling — stops below that
    /// strip, and is not fullscreen as far as the bar is concerned.
    ///
    /// The horizontal test is not decoration: without it a window on the built-in display, which is
    /// taller than an iPad used as a second screen, "reached the top" of the iPad as well, and the
    /// bar there stepped aside for a window that was not even on that screen.
    static func reachesTopOfDisplay(_ window: CGRect, display: CGRect) -> Bool {
        window.maxY >= display.maxY - tolerance
            && window.width >= display.width - tolerance
            && window.minX <= display.minX + tolerance
            && window.maxX >= display.maxX - tolerance
    }

    /// Whether the bar has to leave the screen, by the mode the user chose.
    static func takesBarAway(_ strip: CGRect,
                             windows: [CGRect],
                             fullscreen: Bool,
                             mode: CoverMode,
                             stepsAsideForFullScreen: Bool = true) -> Bool {
        // A full-screen Space is the one thing the bar left the screen for whatever the cover mode:
        // the user had gone somewhere else. Watching a video full screen is the opposite — you want
        // the bar more, not less — so that reason can be switched off, and only that one: an ordinary
        // window dragged over the strip still takes the bar away in step-aside mode.
        if fullscreen, !stepsAsideForFullScreen { return false }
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
}
