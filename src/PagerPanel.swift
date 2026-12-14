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

/// What the pager is drawing. A snapshot, not a subscription: the window server's list is a call, and
/// the desktops change only when the user changes them.
final class PagerModel: ObservableObject {
    @Published var desktops: [UInt64] = []
    @Published var windows: [UInt64: [PagerWindow]] = [:]
    @Published var active: UInt64?
    @Published var rows: Int = 1
    @Published var cellWidth: CGFloat = 96
    /// The display's own shape, in points: a cell is the screen it stands for.
    @Published var display: CGSize = CGSize(width: 1470, height: 956)
    /// Set for a moment when a window would not move, so a drop that did nothing is not silent.
    @Published var refused = false

    /// Write a value only when it has changed.
    ///
    /// A refresh finds the same desktops and the same windows almost every time, and every write is an
    /// objectWillChange that redraws the whole grid. Measured, publishing all five fields once a second
    /// cost 3.6–6.4 % of a core against 0.8–1.8 % with the pager off; with this it costs what the reads
    /// cost, which is nothing.
    func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<PagerModel, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    var size: CGSize {
        Pager.size(count: desktops.count, rows: rows, cellWidth: cellWidth, display: display)
    }

    var cells: [CGRect] {
        Pager.cells(count: desktops.count, rows: rows, cellWidth: cellWidth, display: display)
    }
}

/// The pager itself: a small panel in the bottom right corner, one cell per desktop, a click to go
/// there and a drag to move a window there. KDE's Pager, as the author asked for it.
final class PagerController {
    private var panel: TaskPanel?
    private let model = PagerModel()
    private var timer: Timer?
    /// The screen the pager is on, kept so a refresh costs no lookup.
    private var screen: NSScreen?
    private var displayID: CGDirectDisplayID?
    /// The desktop the panel was last put into, so the round trip happens once per switch rather than
    /// once a second.
    private var joinedSpace: UInt64?

    private let ownPID = ProcessInfo.processInfo.processIdentifier

    // MARK: lifetime

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
    }

    /// Whether the module is on, and how it is set up. Called when a setting changes.
    func show(_ on: Bool) {
        guard on else {
            stop()
            return
        }
        start()
    }

    // MARK: refresh

    /// Re-read the desktops, the windows and the current desktop, then place the panel.
    ///
    /// One second apart: the pager is a map, and a map that redraws every pointer event would cost more
    /// than the bar it sits above. A window dragged to another desktop, a desktop added or removed and a
    /// switch all show up within that second.
    private func refresh() {
        guard let screen = screen ?? Self.mainScreen() else { return }
        if self.screen !== screen {
            self.screen = screen
            displayID = Self.displayID(of: screen)
        }
        guard let displayID else { return }
        let desktops = Spaces.desktops(of: displayID)
        let active = Spaces.currentSpace(of: displayID)
        let windows = PagerList.windows(excluding: ownPID)

        model.desktops = desktops
        model.active = active
        model.windows = Pager.byDesktop(windows, desktops: desktops)
        model.rows = Pager.rows(count: desktops.count, asking: Settings.shared.pagerRows)
        model.cellWidth = CGFloat(Settings.shared.pagerCellWidth)
        model.display = screen.frame.size

        guard !desktops.isEmpty else {
            panel?.orderOut(nil)
            return
        }
        place(on: screen, display: displayID, active: active)
    }

    private func place(on screen: NSScreen, display: CGDirectDisplayID, active: UInt64?) {
        let size = model.size
        guard size.width > 0 else {
            panel?.orderOut(nil)
            return
        }
        let frame = Pager.frame(size: size, screen: screen.frame, barHeight: Geometry.barHeight)
        let panel = panel ?? makePanel()
        self.panel = panel
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFront(nil) }
        // `canJoinAllSpaces` is not durable across a change of the desktops, and a pager that is missing
        // on the desktop you switched to is a pager you cannot switch back with.
        if panel.windowNumber > 0, active != joinedSpace {
            Spaces.join(CGWindowID(panel.windowNumber), to: active)
            joinedSpace = active
        }
    }

    private func makePanel() -> TaskPanel {
        let panel = TaskPanel(contentRect: NSRect(x: 0, y: 0, width: 120, height: 80))
        panel.contentView = NSHostingView(rootView: PagerView(
            model: model,
            onSwitch: { [weak self] space in self?.switchTo(space) },
            onMove: { [weak self] window, space in self?.move(window, to: space) }
        ))
        panel.orderFront(nil)
        return panel
    }

    // MARK: the two gestures

    private func switchTo(_ space: UInt64) {
        guard let displayID else { return }
        _ = Spaces.switchTo(space, on: displayID)
        // Long enough for the window server to have moved, so the highlight lands on the right cell.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.refresh() }
    }

    private func move(_ window: CGWindowID, to space: UInt64) {
        if Spaces.move(window, to: space) {
            refresh()
            return
        }
        // The window server will not take every window — a full-screen window has no desktop to move to,
        // and another application's window can be refused outright. Say so rather than doing nothing.
        model.refused = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.model.refused = false
        }
    }

    // MARK: the screen

    private static func mainScreen() -> NSScreen? {
        // The display whose origin is the window server's: the one a pager in the corner belongs on.
        NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.main
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }
}

/// One cell per desktop, the windows inside them as little rectangles, and the current one marked.
struct PagerView: View {
    static let space = "myBar.pager"

    @ObservedObject var model: PagerModel
    let onSwitch: (UInt64) -> Void
    let onMove: (CGWindowID, UInt64) -> Void

    var body: some View {
        let cells = model.cells
        return ZStack(alignment: .topLeading) {
            ForEach(Array(model.desktops.enumerated()), id: \.offset) { index, desktop in
                if index < cells.count {
                    cell(index: index, desktop: desktop, frame: cells[index], cells: cells)
                }
            }
        }
        .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.9))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(model.refused ? Color.red.opacity(0.7) : Color.primary.opacity(0.12),
                        lineWidth: 1)
        )
        .coordinateSpace(name: Self.space)
    }

    private func cell(index: Int, desktop: UInt64, frame: CGRect, cells: [CGRect]) -> some View {
        let active = model.active == desktop
        let windows = model.windows[desktop] ?? []
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.primary.opacity(active ? 0.16 : 0.08))
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.18),
                              lineWidth: active ? 1.5 : 1)
            // The windows, as the shapes they are on the screen: this is the whole of what a pager is.
            ForEach(windows) { window in
                let mini = Pager.mini(window.frame, in: CGRect(origin: .zero, size: frame.size),
                                      display: CGRect(origin: .zero, size: model.display))
                if !mini.isNull {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.primary.opacity(0.45))
                        .frame(width: mini.width, height: mini.height)
                        .offset(x: mini.minX, y: mini.minY)
                        .gesture(
                            // Dropped on another cell, the window changes desktop; dropped anywhere
                            // else it stays where it is.
                            DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
                                .onEnded { value in
                                    guard let target = Pager.cell(at: value.location, cells: cells),
                                          model.desktops.indices.contains(target),
                                          model.desktops[target] != desktop else { return }
                                    onMove(window.id, model.desktops[target])
                                }
                        )
                }
            }
            Text("\(index + 1)")
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(3)
                .frame(width: frame.width, height: frame.height, alignment: .bottomLeading)
        }
        .frame(width: frame.width, height: frame.height)
        .offset(x: frame.minX, y: frame.minY)
        .contentShape(Rectangle())
        .onTapGesture { onSwitch(desktop) }
        .help("Desktop \(index + 1)")
    }
}
