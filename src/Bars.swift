import AppKit
import CoreGraphics

/// Which screen a window is on, and what a bar per display shows.
///
/// A window does not carry a display: Accessibility hands back a frame in global coordinates and
/// nothing else that says where it is. So the screen holding the *middle* of that frame is the screen
/// the window is on — one answer per window, which is what a row wants. A window straddling two
/// displays stays with the one holding most of it rather than appearing on both.
enum Bars {
    /// The index of the screen a window belongs to.
    ///
    /// A null or empty frame — a window that would not report its size — has no answer, and neither
    /// has one arranged in a gap between displays. Both are `nil`, and the caller keeps such a window
    /// on every bar rather than losing it.
    static func screen(of frame: CGRect, among screens: [CGRect]) -> Int? {
        guard !frame.isNull, !frame.isEmpty else { return nil }
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        if let exact = screens.firstIndex(where: { $0.contains(middle) }) { return exact }
        // The middle fell in a gap, or the window is wider than the screen it is on: the largest
        // overlap is the answer then.
        var best: (index: Int, area: CGFloat)?
        for (index, screen) in screens.enumerated() {
            let overlap = screen.intersection(frame)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }

    /// Accessibility measures from the top of the main display, Cocoa from the bottom.
    static func cocoa(_ frame: CGRect, mainMaxY: CGFloat) -> CGRect {
        guard !frame.isNull else { return frame }
        return CGRect(x: frame.minX, y: mainMaxY - frame.maxY, width: frame.width, height: frame.height)
    }

    /// What decides whether a window would draw the same button in the same place.
    struct Button: Equatable {
        let id: UInt
        let title: String
        let isFrontmost: Bool
        let isMinimized: Bool
        let frame: CGRect

        init(_ window: TaskWindow) {
            id = window.id
            title = window.title
            isFrontmost = window.isFrontmost
            isMinimized = window.isMinimized
            frame = window.frame
        }
    }

    /// Whether two of these are the same button.
    ///
    /// The frame is in here on purpose: it is what decides which display's bar the button belongs to,
    /// so a window dragged to the other screen is a change even though its identity, title and state
    /// are not. Leaving it out is why the button stayed on the bar it came from until the user clicked
    /// another window and changed `isFrontmost`.
    static func sameButton(_ left: Button, _ right: Button) -> Bool {
        left == right
    }

    /// The display a window is on, as the window server numbers displays.
    static func display(of frame: CGRect, screens: [NSScreen]) -> CGDirectDisplayID? {
        guard let index = screen(ofInCocoa: frame, screens: screens) else { return nil }
        return displayID(of: screens[index])
    }

    /// Whether a window belongs on the bar for `display`.
    ///
    /// `true` when nothing can place it — a minimized window, or one arranged in a gap between
    /// displays — for the reason the Space filter fails open: a button taken away is a window the
    /// user cannot reach from the bar at all. One rule, because the panel and the switcher are meant
    /// to give the same answer about where a window is.
    static func onDisplay(_ frame: CGRect, _ display: CGDirectDisplayID, screens: [NSScreen]) -> Bool {
        guard let owner = self.display(of: frame, screens: screens) else { return true }
        return owner == display
    }

    /// The display a screen is, as the window server numbers displays.
    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// The height of the main display: its top edge is the origin of Accessibility's frame of
    /// reference for every screen.
    static var mainMaxY: CGFloat { mainMaxY(of: NSScreen.screens) }

    /// The same answer for a list already in hand. The per-window callers have one, and
    /// `NSScreen.screens` is a system call — asking it once per window cost more than every AX
    /// saving in this pass put together.
    static func mainMaxY(of screens: [NSScreen]) -> CGFloat {
        screens.first(where: { $0.frame.origin == .zero })?.frame.maxY
            ?? screens.first?.frame.maxY ?? 0
    }

    private static func screen(ofInCocoa frame: CGRect, screens: [NSScreen]) -> Int? {
        screen(of: cocoa(frame, mainMaxY: mainMaxY(of: screens)), among: screens.map(\.frame))
    }
}
