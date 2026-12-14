import AppKit
import SwiftUI

/// The windows on every desktop, read from the window server.
///
/// Not from Accessibility, and not for speed: Accessibility answers about the desktop in front and
/// nothing else, so a pager built on it could only ever draw the desktops as empty rooms. The window
/// server keeps the whole map — every window's bounds, and the Space each one lives on — and needs no
/// permission to say so.
enum PagerList {
    /// Below this a rectangle is chrome rather than a window: a tooltip, a status item, a title bar.
    static let smallest: CGFloat = 40

    /// The window server's whole list, unfiltered: the phase a probe times on its own.
    static func windowServerWindows() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements],
                                   kCGNullWindowID) as? [[String: Any]] ?? []
    }

    static func windows(excluding own: pid_t) -> [PagerWindow] {
        let raw = windowServerWindows()
        var result: [PagerWindow] = []
        result.reserveCapacity(raw.count)
        for entry in raw {
            guard let number = entry[kCGWindowNumber as String] as? CGWindowID,
                  (entry[kCGWindowLayer as String] as? Int) == 0,
                  (entry[kCGWindowOwnerPID as String] as? pid_t) != own,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let bounds = entry[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let frame = CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0,
                               width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
            guard frame.width >= smallest, frame.height >= smallest else { continue }
            guard let space = Spaces.spaces(of: number).first else { continue }
            result.append(PagerWindow(id: number, space: space, frame: frame))
        }
        return result
    }
}

/// The pager as the bar knows it: one row of desktops, read once a second from the window server, and
/// the two things a click or a drag on it can ask for.
final class PagerWatcher: ObservableObject {
    @Published var desktops: [UInt64] = []
    @Published var windows: [UInt64: [PagerWindow]] = [:]
    @Published var active: UInt64?
    /// The display this strip stands for: its shape gives the cells their shape.
    @Published var display: CGSize = CGSize(width: 1470, height: 956)
    /// Set for a moment when a window would not move, so a drop that did nothing is not silent.
    @Published var refused = false

    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private var displayID: CGDirectDisplayID?
    private var timer: Timer?

    /// Write a value only when it has changed.
    ///
    /// A refresh finds the same desktops and the same windows almost every time, and every write is an
    /// objectWillChange that redraws the grid. Publishing all of it once a second cost 2.4 % of a core
    /// with spikes to 23 %; with this it costs what the reads cost, about a third of a percent.
    func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<PagerWatcher, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    // MARK: lifetime

    /// Start watching a display, or stop. Called by the bar for each of its strips, so a pager on a
    /// second screen describes that screen's desktops.
    func show(_ on: Bool, display: CGDirectDisplayID?, screen: NSScreen?) {
        guard on, let display, let screen else {
            timer?.invalidate()
            timer = nil
            return
        }
        displayID = display
        update(\.display, screen.frame.size)
        if timer == nil {
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.refresh() }
            timer.tolerance = 0.2
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        refresh()
    }

    private func refresh() {
        guard let displayID else { return }
        let desktops = Spaces.desktops(of: displayID)
        let active = Spaces.currentSpace(of: displayID)
        let windows = PagerList.windows(excluding: ownPID)
        update(\.desktops, desktops)
        update(\.active, active)
        update(\.windows, Pager.byDesktop(windows, desktops: desktops))
    }

    // MARK: the two gestures

    func switchTo(_ space: UInt64) {
        guard let displayID else { return }
        _ = Spaces.switchTo(space, on: displayID)
        // Long enough for the window server to have moved, so the highlight lands on the right cell.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.refresh() }
    }

    func move(_ window: CGWindowID, to space: UInt64) {
        if Spaces.move(window, to: space) {
            refresh()
            return
        }
        // The window server will not take every window — a full-screen window has no desktop to move
        // to, and another application's window can be refused outright. Say so rather than do nothing.
        refused = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.refused = false }
    }
}

/// The pager in the bar: one cell per desktop, the windows inside them as little rectangles, the
/// current desktop marked, a click to switch and a drag of a window to another cell to move it there.
struct PagerStrip: View {
    static let space = "myBar.pager"

    @ObservedObject var pager: PagerWatcher
    /// The bar's own height, which is what the cells are sized from.
    let barHeight: CGFloat

    var body: some View {
        let size = Pager.cellSize(barHeight: barHeight, display: pager.display)
        let cells = Pager.cells(count: pager.desktops.count, cell: size)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(pager.desktops.enumerated()), id: \.offset) { index, desktop in
                if index < cells.count {
                    desktopCell(index: index, desktop: desktop, frame: cells[index], cells: cells)
                }
            }
        }
        .frame(width: Pager.width(count: pager.desktops.count, cell: size), height: size.height,
               alignment: .topLeading)
        .coordinateSpace(name: Self.space)
        .help("Desktops — click to switch, drag a window to another one")
    }

    private func desktopCell(index: Int, desktop: UInt64, frame: CGRect, cells: [CGRect]) -> some View {
        let active = pager.active == desktop
        let windows = pager.windows[desktop] ?? []
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.primary.opacity(active ? 0.22 : 0.10))
            // A refused move turns every outline red for a moment: a drop that did nothing is the one
            // thing a pager must not do silently.
            RoundedRectangle(cornerRadius: 3)
                .strokeBorder(pager.refused ? Color.red.opacity(0.8)
                                            : (active ? Color.accentColor : Color.primary.opacity(0.18)),
                              lineWidth: active || pager.refused ? 1.5 : 1)
            ForEach(windows) { window in
                let mini = Pager.mini(window.frame, in: CGRect(origin: .zero, size: frame.size),
                                      display: CGRect(origin: .zero, size: pager.display))
                if !mini.isNull {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.primary.opacity(0.5))
                        .frame(width: mini.width, height: mini.height)
                        .offset(x: mini.minX, y: mini.minY)
                        // Simultaneous, and with a tap of its own: a window's rectangle covers most of
                        // a cell — a maximized window covers nearly all of it — so a drag that took the
                        // gesture exclusively would swallow the click that switches desktops. Measured
                        // the hard way: clicking the middle of a cell did nothing, clicking the edge of
                        // it worked.
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
                                .onEnded { value in
                                    guard let target = Pager.cell(at: value.location, cells: cells),
                                          pager.desktops.indices.contains(target),
                                          pager.desktops[target] != desktop else { return }
                                    pager.move(window.id, to: pager.desktops[target])
                                }
                        )
                        .onTapGesture { pager.switchTo(desktop) }
                }
            }
        }
        .frame(width: frame.width, height: frame.height)
        .offset(x: frame.minX, y: frame.minY)
        .contentShape(Rectangle())
        .onTapGesture { pager.switchTo(desktop) }
        .help("Desktop \(index + 1)")
    }
}
