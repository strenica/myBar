import CoreGraphics
import Dispatch

/// What one axis of a right-drag does to a window.
///
/// Not a plain edge set, because "both edges move" is not "the window grows from its left" — it is
/// the window growing around its centre, and the two need different arithmetic. Naming the three
/// cases says which.
enum ResizeAxis: Equatable {
    /// This axis does not change: the side band you pressed belongs to the other axis.
    case none
    /// The near edge follows the pointer and the far edge stays put.
    case start
    /// The far edge follows the pointer and the near edge stays put.
    case end
    /// Both edges move: one follows the pointer, the other mirrors it, so the centre stays where it
    /// is. This is what the middle of a window does.
    case both
}

/// Which edges of a window a right-drag has hold of, per axis.
struct ResizeZone: Equatable {
    let horizontal: ResizeAxis
    let vertical: ResizeAxis

    /// Nothing to resize on either axis. Never produced by `Resize.zone` — a press in the middle is
    /// a resize from the centre — but the shape needs an empty value.
    static let none = ResizeZone(horizontal: .none, vertical: .none)

    var isEmpty: Bool { horizontal == .none && vertical == .none }
}

/// The rule that decides what a right-drag does to a window.
///
/// Plain functions, apart from the tap for the same reason `Zoom` is apart from `ZoomTap`: the
/// arithmetic is the part worth pinning down, and it can be tested without a window server, an event
/// tap or a permission.
enum Resize {
    /// How close to an edge counts as that edge.
    ///
    /// A fixed distance rather than a share of the window, because a band that scaled would put a
    /// 40 pt dialog's corner somewhere other than where the same corner is on a full screen window.
    /// 24 pt is roughly what the system's own resize edge is made of.
    static let band: CGFloat = 24

    /// The smallest frame the arithmetic will produce, in points.
    ///
    /// Not the application's minimum — only it knows that, and it clamps whatever it is given. This
    /// is the floor that keeps a drag past the opposite edge from writing a negative size, which
    /// some applications answer by refusing every later write for the rest of the gesture.
    static let minimum = CGSize(width: 40, height: 40)

    /// Which edges a press at `point` has hold of.
    ///
    /// Three answers, and the pointer's distance from each edge decides which: within the band of
    /// one vertical and one horizontal edge is a corner and both axes move; within one edge only is
    /// a side and the other axis is left alone; anywhere else is the middle, and both axes move
    /// around the centre.
    ///
    /// The band is capped at a third of the window so a small window still has a middle: without the
    /// cap a 40 pt wide dialog was band from edge to edge and had no centre to grab.
    static func zone(at point: CGPoint, in frame: CGRect, band: CGFloat = Resize.band) -> ResizeZone {
        guard frame.width > 0, frame.height > 0 else { return .none }
        let bandX = min(band, frame.width / 3)
        let bandY = min(band, frame.height / 3)
        let left = point.x - frame.minX <= bandX
        let right = frame.maxX - point.x <= bandX
        let top = point.y - frame.minY <= bandY
        let bottom = frame.maxY - point.y <= bandY
        let horizontal: ResizeAxis = left ? .start : (right ? .end : .none)
        let vertical: ResizeAxis = top ? .start : (bottom ? .end : .none)
        switch (horizontal, vertical) {
        case (.none, .none):
            return ResizeZone(horizontal: .both, vertical: .both)
        case (.none, _):
            return ResizeZone(horizontal: .none, vertical: vertical)
        case (_, .none):
            return ResizeZone(horizontal: horizontal, vertical: .none)
        default:
            return ResizeZone(horizontal: horizontal, vertical: vertical)
        }
    }

    /// Whether a right-button press at a hit belongs to the resizer.
    ///
    /// The chord is the same one that moves a window, deliberately: resizing shares the module, so
    /// there is one thing to learn and one thing to hold, and a right-button press without it is left
    /// entirely to the application — no Accessibility call, no menu deferred, nothing touched.
    ///
    /// The bar's own panels are refused for the reason the mover refuses them: an Accessibility
    /// write is carried out by the process that owns the element, so writing a size to one of our
    /// own windows would run AppKit's window code here, on the tap thread, and trap.
    static func claims(flags: CGEventFlags, chord: MoveChord, hit: ZoomHit, pid: pid_t,
                       own: pid_t) -> Bool {
        guard chord.tests(flags) else { return false }
        guard pid != 0, pid != own else { return false }
        guard hit.window.width > 0, hit.window.height > 0 else { return false }
        return hit.window.contains(hit.point)
    }

    /// What the write is measured against: a monotonic clock in seconds.
    static func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }

    /// The longest a drag will go between writes, in seconds.
    static let longestPause: Double = 0.04

    /// How long to wait after a write before writing again.
    ///
    /// A write is carried out by the application, on its own thread, and a resize makes it lay its
    /// contents out again: measured here at 2.1 ms on a Chromium window and 3.5 ms on a TextEdit
    /// document, and worse on a heavy page. A pointer delivers a drag event every 8 ms, so a window
    /// whose write costs 12 ms can never be resized one write per event — the events queue up and the
    /// window trails the hand further the longer the drag runs, which is the lag this is here for.
    /// Twice the cost of the last write keeps the tap inside half its budget, and what is skipped is
    /// only a position that the next write replaces anyway.
    static func pause(after cost: Double) -> Double {
        min(longestPause, 2 * max(0, cost))
    }

    /// Where the window's edges go while the pointer is at `point`.
    ///
    /// Measured from the frame and the pointer position of the grab, not from the last frame
    /// written: an application that rounds the size it is given — anything on a character grid —
    /// would otherwise leave its error behind on every event, and the edge would trail further
    /// behind the pointer the longer the drag ran.
    ///
    /// A `.both` axis doubles the pointer's travel, deliberately: the edge you drag toward follows
    /// your hand exactly, and the opposite edge mirrors it. Anything else would make the edge you
    /// are watching move at half speed.
    static func frame(_ frame: CGRect, from grab: CGPoint, to point: CGPoint,
                      zone: ResizeZone, minimum: CGSize = Resize.minimum) -> CGRect {
        let dx = point.x - grab.x
        let dy = point.y - grab.y
        var box = frame
        switch zone.horizontal {
        case .none:
            break
        case .start:
            let width = max(minimum.width, frame.width - dx)
            box.size.width = width
            box.origin.x = frame.maxX - width
        case .end:
            box.size.width = max(minimum.width, frame.width + dx)
        case .both:
            let width = max(minimum.width, frame.width + 2 * dx)
            box.size.width = width
            box.origin.x = frame.midX - width / 2
        }
        // Accessibility's y grows downwards, so the bottom edge is the far one: `dy` positive is the
        // pointer going down, which is the bottom edge following it.
        switch zone.vertical {
        case .none:
            break
        case .start:
            let height = max(minimum.height, frame.height - dy)
            box.size.height = height
            box.origin.y = frame.maxY - height
        case .end:
            box.size.height = max(minimum.height, frame.height + dy)
        case .both:
            let height = max(minimum.height, frame.height + 2 * dy)
            box.size.height = height
            box.origin.y = frame.midY - height / 2
        }
        return box
    }
}
