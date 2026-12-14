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

/// The pager's arithmetic: a grid of desktops, the little window rectangles inside them, and where the
/// panel goes. Pure, so the geometry can be pinned down without a screen or a window server.
enum Pager {
    /// Between two desktop cells.
    static let gap: CGFloat = 6
    /// Around all of them, inside the panel.
    static let padding: CGFloat = 8
    /// Between the panel and the corner of the screen.
    static let margin: CGFloat = 14
    /// The narrowest and widest a cell is allowed to get, in points.
    static let smallestCell: CGFloat = 56
    static let largestCell: CGFloat = 200

    /// How many rows a pager of `count` desktops actually has.
    ///
    /// Asked for rows are clamped to what fits: one row is what a two-desktop pager wants (both side by
    /// side, the way the author asked for it), and asking for more rows than there are desktops would
    /// leave a column of empty cells.
    static func rows(count: Int, asking: Int) -> Int {
        guard count > 0 else { return 1 }
        return min(max(1, asking), count)
    }

    static func columns(count: Int, rows: Int) -> Int {
        guard count > 0, rows > 0 else { return 0 }
        return (count + rows - 1) / rows
    }

    /// One cell, sized to the display's own shape so a desktop looks like the screen it stands for.
    static func cellSize(width: CGFloat, display: CGSize) -> CGSize {
        let clamped = min(largestCell, max(smallestCell, width))
        guard display.width > 0, display.height > 0 else { return CGSize(width: clamped, height: clamped) }
        return CGSize(width: clamped, height: (clamped * display.height / display.width).rounded())
    }

    /// The panel's size for a pager of `count` desktops, in points.
    static func size(count: Int, rows: Int, cellWidth: CGFloat, display: CGSize) -> CGSize {
        guard count > 0 else { return .zero }
        let cell = cellSize(width: cellWidth, display: display)
        let columns = self.columns(count: count, rows: rows)
        return CGSize(
            width: padding * 2 + CGFloat(columns) * cell.width + CGFloat(max(0, columns - 1)) * gap,
            height: padding * 2 + CGFloat(rows) * cell.height + CGFloat(max(0, rows - 1)) * gap
        )
    }

    /// Where each desktop's cell is, in the panel's own coordinates with the origin at its top left.
    static func cells(count: Int, rows: Int, cellWidth: CGFloat, display: CGSize) -> [CGRect] {
        guard count > 0, rows > 0 else { return [] }
        let cell = cellSize(width: cellWidth, display: display)
        return (0..<count).map { index in
            // Across first, then down: reading order, which is how the desktops are numbered.
            let column = index % self.columns(count: count, rows: rows)
            let row = index / self.columns(count: count, rows: rows)
            return CGRect(
                x: padding + CGFloat(column) * (cell.width + gap),
                y: padding + CGFloat(row) * (cell.height + gap),
                width: cell.width,
                height: cell.height
            )
        }
    }

    /// Which desktop a point is over. `nil` for the padding between cells.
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
            width: max(3, frame.width * scaleX),
            height: max(3, frame.height * scaleY)
        )
        // Cut at the cell, not inside it: a window that reaches the screen's edge reaches the cell's
        // edge too, which is what makes the little map readable at a glance.
        let inside = box.intersection(cell)
        return inside.isNull ? .null : inside
    }

    /// Where the panel sits: the bottom right corner, just above the bar.
    ///
    /// In Cocoa coordinates, which is what a window frame wants. Above the bar rather than over it: the
    /// bar is a strip of buttons across the whole width and covering its right end would take the cup
    /// and the gear away.
    static func frame(size: CGSize, screen: CGRect, barHeight: CGFloat, margin: CGFloat = Pager.margin)
        -> CGRect {
        CGRect(x: screen.maxX - size.width - margin,
               y: screen.minY + barHeight + margin,
               width: size.width,
               height: size.height)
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
