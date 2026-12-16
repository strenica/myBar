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

    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private var displayID: CGDirectDisplayID?
    private var timer: Timer?
    /// How many switches have been asked for. A check that arrives late is answering about a desktop
    /// the user is no longer asking for.
    private var switchTickets = 0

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
        // Pinned: the order is last time's, reconciled with what is there now, so an icon never moves
        // under the pointer.
        let fresh = Spaces.desktops(of: displayID)
        let desktops = Pager.ordered(fresh, remembered: Settings.shared.desktopOrder)
        if desktops != Settings.shared.desktopOrder { Settings.shared.desktopOrder = desktops }
        let active = Spaces.currentSpace(of: displayID)
        let windows = PagerList.windows(excluding: ownPID)
        update(\.desktops, desktops)
        update(\.active, active)
        update(\.windows, Pager.byDesktop(windows, desktops: desktops))
    }

    // MARK: the two gestures

    func switchTo(_ space: UInt64) {
        guard let displayID, space != active else { return }
        switchTickets &+= 1
        let ticket = switchTickets
        _ = Spaces.switchTo(space, on: displayID)
        // Quickly, so the accent is on the desktop you are looking at: a highlight that lags is a
        // highlight that lies about which icon is you. The space-change notification refreshes too, and
        // whichever arrives first wins — `update` drops the second.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.refresh() }
        // And a look at where the screen actually is, because the window server can move its own
        // bookkeeping and leave the display on the desktop you came from: the cell lights up, the row
        // changes to the new desktop's windows, and the windows you were looking at are still there and
        // still clickable. Reported from use as desktops "carrying over apps". The window server
        // answers this by naming the Spaces of the window on top — measured agreeing in 24 of 24
        // healthy switches, and taking tens of milliseconds to get there — so a disagreement this late
        // is the screen and not a transition in flight. One more press is what puts a display back on
        // the desktop it was told about, and pressing the one already in front costs nothing: measured,
        // 4,831 of 5,621,280 pixels changed, no transition, no flicker.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.switchTickets == ticket, let displayID = self.displayID,
                  Spaces.currentSpace(of: displayID) == space,
                  Spaces.frontWindowIsOnActiveDesktop() == false else { return }
            _ = Spaces.switchTo(space, on: displayID)
            self.refresh()
        }
    }
}

/// The pager in the bar: one numbered cell per desktop, the desktop you are on filled with the accent
/// colour, and a click to go to another.
///
/// Numbers rather than a picture of each desktop's windows: a cell is 22 pt tall, and at that size a
/// window is a grey blob that says nothing. A number says which desktop it is, which is also the only
/// thing a user can check at a glance — "the current one is lit, and it is number 2".
struct PagerStrip: View {
    @ObservedObject var pager: PagerWatcher
    /// The bar's own height, which is what the cells are sized from.
    let barHeight: CGFloat

    var body: some View {
        let size = Pager.cellSize(barHeight: barHeight, display: pager.display)
        return HStack(spacing: Pager.gap) {
            ForEach(Array(pager.desktops.enumerated()), id: \.offset) { index, desktop in
                cell(index: index, desktop: desktop, size: size)
            }
        }
        .frame(height: size.height)
    }

    private func cell(index: Int, desktop: UInt64, size: CGSize) -> some View {
        let active = pager.active == desktop
        let count = pager.windows[desktop]?.count ?? 0
        return Text("\(index + 1)")
            .font(.system(size: 10, weight: active ? .semibold : .regular))
            .foregroundStyle(active ? Color(nsColor: .alternateSelectedControlTextColor) : .secondary)
            .frame(width: size.width, height: size.height)
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .fill(active ? Color.accentColor : Color.primary.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.18), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 3))
            .onTapGesture { pager.switchTo(desktop) }
            .help("Desktop \(index + 1) — \(count) window\(count == 1 ? "" : "s")")
    }
}
