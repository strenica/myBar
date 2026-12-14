import CoreGraphics

/// One window, as a pager needs it: which desktop it lives on and where it sits on the screen.
///
/// Read from the window server rather than from Accessibility, and that is the whole reason the pager
/// can show more than one desktop at a time: Accessibility answers about the desktop in front and says
/// nothing at all about the windows on the others, while the window server keeps the whole picture and
/// will name each window's Space.
struct PagerWindow: Equatable, Identifiable {
    let id: CGWindowID
    /// The Space the window lives on. A window on several is drawn on the first that is a desktop.
    let space: UInt64
    /// Its frame in Accessibility's coordinates: origin at the top left of the main display.
    let frame: CGRect
}

/// The pager's arithmetic: a row of desktop cells that fits in the bar, the little window rectangles
/// inside them, and which cell a point is over. Pure, so the geometry can be pinned down without a
/// screen or a window server.
enum Pager {
    /// Between two desktop cells.
    static let gap: CGFloat = 3

    /// How much of the bar's height a cell leaves for the bar's own breathing room.
    static let inset: CGFloat = 10

    /// One desktop cell, sized by the bar it lives in and shaped like the display it stands for.
    ///
    /// The bar decides the height — a cell taller than the bar is a cell clipped by the bar — and the
    /// display decides the shape, so a desktop reads as a little screen rather than as a square. A bar
    /// too short to draw anything still gets a floor, because a cell of no height is a cell that cannot
    /// be clicked.
    static func cellSize(barHeight: CGFloat, display: CGSize) -> CGSize {
        let height = max(14, (barHeight - inset).rounded())
        guard display.width > 0, display.height > 0 else { return CGSize(width: height, height: height) }
        return CGSize(width: (height * display.width / display.height).rounded(), height: height)
    }

    /// Where each desktop's cell is, in the strip's own coordinates with the origin at its top left.
    static func cells(count: Int, cell: CGSize, gap: CGFloat = Pager.gap) -> [CGRect] {
        guard count > 0 else { return [] }
        return (0..<count).map { index in
            CGRect(x: CGFloat(index) * (cell.width + gap), y: 0,
                   width: cell.width, height: cell.height)
        }
    }

    /// The width a strip of `count` cells takes in the bar.
    static func width(count: Int, cell: CGSize, gap: CGFloat = Pager.gap) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * cell.width + CGFloat(count - 1) * gap
    }

    /// Which desktop a point is over. `nil` for the gap between cells.
    static func cell(at point: CGPoint, cells: [CGRect]) -> Int? {
        cells.firstIndex { $0.contains(point) }
    }

    /// A window's own frame, drawn inside a cell.
    ///
    /// Scaled from the display's shape, so a window hugging the right edge of the screen hugs the right
    /// edge of the cell, and cut at the cell's edge for a window that hangs off the display.
    static func mini(_ frame: CGRect, in cell: CGRect, display: CGRect) -> CGRect {
        guard display.width > 0, display.height > 0 else { return .null }
        let scaleX = cell.width / display.width
        let scaleY = cell.height / display.height
        let box = CGRect(
            x: cell.minX + (frame.minX - display.minX) * scaleX,
            y: cell.minY + (frame.minY - display.minY) * scaleY,
            width: max(2, frame.width * scaleX),
            height: max(2, frame.height * scaleY)
        )
        // Cut at the cell, not inside it: a window that reaches the screen's edge reaches the cell's
        // edge too, which is what makes the little map readable at a glance.
        let inside = box.intersection(cell)
        return inside.isNull ? .null : inside
    }

    /// The windows to draw, grouped by desktop, in the order the desktops are numbered.
    ///
    /// `windows` is the whole list; `desktops` the Space ids in order. A window on no desktop in the
    /// list is dropped: it is on a full-screen Space, or the window server would not say.
    static func byDesktop(_ windows: [PagerWindow], desktops: [UInt64]) -> [UInt64: [PagerWindow]] {
        var grouped: [UInt64: [PagerWindow]] = [:]
        for window in windows where desktops.contains(window.space) {
            grouped[window.space, default: []].append(window)
        }
        return grouped
    }
}
