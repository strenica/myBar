import CoreGraphics
import Foundation

/// The rules that decide what the bar looks like when accessibility is taken seriously, as functions
/// with no window server in them so the tests can reach them.
enum Access {
    /// The range the title text may be drawn at, in points.
    static let titleSize: ClosedRange<Double> = 10...16
    /// The range an icon-only button may be widened to, in points.
    static let buttonWidth: ClosedRange<Double> = 28...80

    /// The user's own switch and the system's are the same request: either one is enough.
    static func highContrast(user: Bool, system: Bool) -> Bool { user || system }

    /// Reduce Transparency means the bar must be opaque, whatever the opacity slider says.
    static func opacity(user: Double, reduceTransparency: Bool) -> Double {
        reduceTransparency ? 1 : user
    }

    /// The narrowest an icon-only button is allowed to be. A button never gets narrower than the icon
    /// it holds, so a large icon cannot be clipped by a small minimum.
    static func iconButtonWidth(minimum: Double, iconSide: CGFloat) -> CGFloat {
        max(CGFloat(minimum), iconSide + 12)
    }
}
