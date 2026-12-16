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

    /// A switch in flight: where it is going, which way round, and how many presses it still owes.
    private struct Move {
        let wanted: UInt64
        let display: CGDirectDisplayID
        let ticket: Int
        let forward: Bool
        var remaining: Int
        /// Where the display was after the last look, to tell "not there yet" from "not moving".
        var lastSeen: UInt64?
        var presses: Int
    }

    func switchTo(_ space: UInt64) {
        guard let displayID, space != active, let from = active else { return }
        switchTickets &+= 1
        let ticket = switchTickets
        // The instant switch, for anyone who wants the speed more than a finished screen: a straight
        // request to the window server that arrives at once and leaves the desktop being left drawn
        // behind this one (see `SwitchKeys` for that measurement). The setting says so, because nothing
        // in a click can hint at the difference.
        if Settings.shared.pagerInstant {
            _ = Spaces.switchTo(space, on: displayID)
            refreshSoon(ticket)
            return
        }
        refreshSoon(ticket)
        // The system's own switch, one desktop at a time, because the window server's private call does
        // not finish the move — see `SwitchKeys` for the measurement.
        let order = desktops
        guard order.count > 1, let here = order.firstIndex(of: from),
              let there = order.firstIndex(of: space) else {
            _ = Spaces.switchTo(space, on: displayID)
            return
        }
        // Which way round is the one that does not wrap: the shortcut stops at the last desktop rather
        // than carrying on to the first — measured, going right from the last one moved nothing — so a
        // pager that assumed the ring would press into a wall and then fall back to the window server.
        // Every press is followed by a look at where the display actually is, so the count is only a
        // ceiling: a desktop list a second out of date costs a step or two, never the wrong desktop.
        press(Move(wanted: space, display: displayID, ticket: ticket, forward: there > here,
                   remaining: order.count, lastSeen: from, presses: 0))
    }

    /// A refresh a moment later, so the accent is on the desktop you are looking at: a highlight that
    /// lags is a highlight that lies about which icon is you. The space-change notification refreshes
    /// too, and whichever arrives first wins — `update` drops the second.
    private func refreshSoon(_ ticket: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, self.switchTickets == ticket else { return }
            self.refresh()
        }
    }

    /// One press, then a look at where the display went.
    ///
    /// One press at a time on purpose: each one animates a desktop's width, and a press sent into an
    /// animation is a press the window server can drop. A press that moves nothing, twice running, is a
    /// shortcut turned off in System Settings or a permission that was refused — the window server is
    /// asked then, and moves the display without finishing the job rather than not moving it at all.
    ///
    /// The first press raises the Automation prompt, and it runs off the main thread for that reason:
    /// the answer takes as long as the user takes, and a bar frozen behind a dialog is a bar that cannot
    /// be clicked until they come back to it.
    private func press(_ move: Move) {
        guard switchTickets == move.ticket else { return }
        guard move.remaining > 0 else { refresh(); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let pressed = SwitchKeys.move(forward: move.forward)
            DispatchQueue.main.async {
                guard let self, self.switchTickets == move.ticket,
                      let displayID = self.displayID else { return }
                var next = move
                next.presses += 1
                // Measured: the shortcut moves the display in about 690 ms and returns at about 750,
                // so a look sooner than this reads a switch that is happening as one that did not.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    guard self.switchTickets == move.ticket else { return }
                    let now = Spaces.currentSpace(of: displayID)
                    if now == move.wanted {
                        self.refresh()
                        return
                    }
                    next.remaining -= 1
                    if !pressed || (now == move.lastSeen && next.presses > 1) {
                        _ = Spaces.switchTo(move.wanted, on: displayID)
                        self.refresh()
                        return
                    }
                    next.lastSeen = now
                    self.press(next)
                }
            }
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
