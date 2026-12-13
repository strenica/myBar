import CoreGraphics
import Foundation

/// What the Accessibility hit-test found under a double-click.
///
/// The role of the element itself and of its ancestors up to the window, plus where the click
/// landed. Kept as plain data so the decision can be tested without a window server.
struct ZoomHit {
    let role: String
    let ancestors: [String]
    let point: CGPoint
    let window: CGRect
}

/// The rule that decides whether myBar takes a title-bar double-click away from the application.
///
/// Only the Dock can reserve screen space. With the Dock hidden, an application's own zoom runs its
/// window to the bottom edge of the screen and covers the bar — and rewriting the frame afterwards
/// does not work: a window that is already zoomed refuses the new size (measured on Chromium, which
/// accepted the write and kept its 923 pt frame through three seconds of polling), while resizing a
/// window that was never zoomed holds. So the double-click has to be taken before the application
/// acts on it, and the window is given the frame a zoom would have produced if the screen ended at
/// the bar.
enum Zoom {
    /// How much of the window's top counts as "title bar".
    ///
    /// AppKit puts its title bar in the first ~28 pt and reports the window itself under the
    /// pointer there. A Chromium window draws its tab strip in the first ~40 pt and reports a stack
    /// of groups. 40 pt covers both; the role checks below are what keep the band from swallowing
    /// clicks that belong to something else.
    static let band: CGFloat = 40

    /// Elements that own their clicks. Swallowing the second click would stop a control from
    /// doing what it does twice (a segmented control's second press, a text field's word select).
    private static let owners: Set<String> = [
        "AXButton", "AXRadioButton", "AXCheckBox", "AXSlider", "AXTextField", "AXComboBox",
        "AXMenuButton", "AXPopUpButton", "AXMenuItem", "AXLink", "AXDisclosureTriangle",
        "AXSegmentedControl", "AXTabGroup", "AXColorWell", "AXStepper"
    ]

    /// Links are in `owners` too — a double-click on a link should open it twice, not maximize the
    /// window that contains it.

    /// Content, where a double-click is a word selection or a page action rather than a zoom.
    /// Static text is not in here: an AppKit window's own title is static text in the title bar.
    ///
    /// Neither `AXScrollArea` nor `AXWebArea` is in here, and that is deliberate. An application
    /// that draws its own title bar — a frameless window whose chrome is a web page — reports its
    /// whole window as a scroll area *or* as a web area, depending on what the page has loaded, so
    /// refusing either one made the rule depend on the AX tree of the moment: the same window
    /// worked, then stopped working, then worked again. What is left refuses the cases that really
    /// are content: a text area (word selection), a table or a list, an image, a canvas or a movie.
    /// A page keeps its double-clicks *below* the band; inside the top 40 pt it is chrome, which is
    /// where a window with no title bar keeps its draggable strip.
    private static let content: Set<String> = [
        "AXTextArea", "AXTable", "AXOutline", "AXList", "AXImage", "AXCanvas", "AXGraphics"
    ]

    /// Whether the double-click at `hit` should be handled by the bar instead of the application.
    static func claims(_ hit: ZoomHit) -> Bool {
        guard hit.window.width > 0, hit.window.height > 0 else { return false }
        guard hit.point.y >= hit.window.minY, hit.point.y <= hit.window.minY + band,
              hit.point.x >= hit.window.minX, hit.point.x <= hit.window.maxX else { return false }
        if owners.contains(hit.role) { return false }
        if hit.ancestors.contains(where: { owners.contains($0) }) { return false }
        if hit.ancestors.contains(where: { content.contains($0) }) { return false }
        if content.contains(hit.role) { return false }
        return true
    }

    /// The frame a zoom should produce: the screen's usable area, cut at the top of the bar.
    static func maximized(visible: CGRect, strip: CGRect) -> CGRect {
        let bottom = min(strip.maxY, visible.maxY)
        return CGRect(x: visible.minX, y: bottom,
                      width: visible.width, height: max(0, visible.maxY - bottom))
    }

    /// Accessibility measures window frames from the top of the display, Cocoa from the bottom.
    /// Getting this wrong puts a maximized window at the menu bar instead of on the bar.
    static func accessibility(_ frame: CGRect, screenMaxY: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: screenMaxY - frame.maxY, width: frame.width, height: frame.height)
    }

    /// What to do with a claimed double-click.
    enum Decision {
        /// Give the window the frame a zoom would have if the screen ended at the bar.
        case maximize
        /// Put back the frame it had before myBar maximized it.
        case restore
        /// Swallow the click and change nothing: the window already sits in the frame myBar would
        /// give it, and there is no earlier frame to put back. Handing the click to the application
        /// here is what made a second double-click zoom the window over the bar — the work area
        /// reaches past the strip, and the application zooms to all of it.
        case hold
        /// Leave the click to the application — the window is already larger than the bar allows,
        /// which is the application's own zoom, and only the application can undo it.
        case pass
    }

    /// Decided from the window's frame, because a window that has already zoomed refuses to be
    /// resized back (measured on Chromium and AppKit): swallowing its double-click would leave it
    /// stuck with no way back, so those clicks are passed through.
    static func decide(current: CGRect, target: CGRect, hasSaved: Bool) -> Decision {
        if isMaximized(current, target: target) { return hasSaved ? .restore : .hold }
        // Accessibility frames grow downwards, so a larger maxY means the window reaches further
        // into the strip — the application zoomed it, or it was dragged there.
        if isLargerThanTarget(current, target: target) { return .pass }
        return .maximize
    }

    /// Which display a click belongs to.
    ///
    /// `CGEvent.location` is in the window server's coordinates, whose origin is the top of the *main*
    /// display; a display's frame is Cocoa, whose origin is its own bottom left. On the main display
    /// the two rectangles coincide, which is why comparing them directly looked right — on a second
    /// display it does not, and any part of that screen outside the first display's vertical range
    /// matched no display at all, so the click was handed to the application and its own zoom ran over
    /// the bar.
    static func display(containing point: CGPoint, displays: [CGRect], mainMaxY: CGFloat) -> Int? {
        let cocoa = CGPoint(x: point.x, y: mainMaxY - point.y)
        return displays.firstIndex { $0.contains(cocoa) }
    }

    /// A frame to put back, kept clear of the bar.
    ///
    /// What myBar remembers is the frame the window had before it was maximized, and that frame can
    /// itself reach under the strip: the application's own zoom did, a window last used before this
    /// display had a bar did. Restored verbatim, the second double-click visibly broke the one rule the
    /// bar makes — the bottom now stops at the bar's top edge instead.
    static func restored(_ frame: CGRect, limit: CGRect) -> CGRect {
        guard frame.maxY > limit.maxY else { return frame }
        var cut = frame
        cut.size.height = max(1, limit.maxY - frame.minY)
        return cut
    }

    /// Whether the window sits lower than the frame myBar would give it.
    ///
    /// `decide` passes those clicks to the application, because that is how its own zoom is undone —
    /// but a window that is only larger than the strip will often take the frame, so `ZoomTap`
    /// tries it first and passes the click on only when nothing moved.
    static func isLargerThanTarget(_ window: CGRect, target: CGRect, tolerance: CGFloat = 2) -> Bool {
        window.maxY > target.maxY + tolerance
    }

    /// Whether a window already sits in the zoomed frame — either because the system zoomed it or
    /// because this rule did — so the next double-click has to restore rather than maximize.
    ///
    /// The slack is 12 pt, not 2, because an application with a size grid does not take the frame
    /// exactly: a terminal snapping to whole rows came back 6 pt taller than the frame it was given,
    /// which read as "not maximized", was passed to the application, and the application zoomed it
    /// to the whole work area — over the bar. A window that overshoots by a character row is still
    /// one myBar maximized; the application's own zoom overshoots by the height of the work area.
    static func isMaximized(_ window: CGRect, target: CGRect, tolerance: CGFloat = 12) -> Bool {
        abs(window.minX - target.minX) <= tolerance
            && abs(window.minY - target.minY) <= tolerance
            && abs(window.width - target.width) <= tolerance
            && abs(window.height - target.height) <= tolerance
    }
}
