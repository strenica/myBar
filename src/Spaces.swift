import AppKit
import CoreGraphics

/// The window server's own answer to "which desktop is this window on".
///
/// Accessibility is already desktop-aware — asked on desktop 2 it reports none of the windows that
/// are on desktop 1 — but it says nothing about the windows it leaves out, so an application whose
/// windows are all on another desktop looks like an application with no window at all and lands in
/// the tray. `currentSpaceOnly` closes that gap: the bar's buttons and its tray then describe one
/// desktop, the one the user is looking at.
enum Spaces {
    /// The Space in front, as the window server numbers it. `nil` when it will not say.
    static func active() -> UInt64? {
        let space = CGSGetActiveSpace(CGSMainConnectionID())
        return space == 0 ? nil : space
    }

    /// The windows being drawn right now. A window on another Space, a minimized one and the windows
    /// of a hidden application are all absent — which is why this is only ever half the answer.
    ///
    /// Read here rather than taken from the occlusion tick: that would be up to a tick and a poll old,
    /// and a window minimized or dragged to another desktop posts no notification, so the row would
    /// briefly list a window that is not on this desktop.
    static func drawn() -> Set<CGWindowID> {
        let list = Occlusion.windowServerList() ?? []
        var ids: Set<CGWindowID> = []
        ids.reserveCapacity(list.count)
        for entry in list {
            if let number = entry[kCGWindowNumber as String] as? CGWindowID { ids.insert(number) }
        }
        return ids
    }

    /// The Spaces a window lives on. Empty when the window server names none or refuses.
    static func spaces(of window: CGWindowID) -> [UInt64] {
        let answer = CGSCopySpacesForWindows(CGSMainConnectionID(), Self.allSpacesMask,
                                             [window] as CFArray) as? [Int] ?? []
        return answer.filter { $0 > 0 }.map(UInt64.init)
    }

    /// Every kind of Space at once, or the answer leaves out the desktops the user is not on.
    private static let allSpacesMask: UInt32 = 0x7

    /// The window server's id for a window Accessibility handed us. Zero when it will not say.
    ///
    /// A window's id never changes while the window lives, and this is one Accessibility round trip
    /// per window per poll — 80 µs each — for an answer that was known the first time. The key is the
    /// element's hash *and* its process, so a recycled hash cannot answer for a dead window.
    static func windowID(of element: AXUIElement) -> CGWindowID? {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        let key = WindowKey(hash: UInt(CFHash(element)), pid: pid)
        if let known = windowIDs[key] { return known }
        var id: CGWindowID = 0
        guard _AXUIElementGetWindow(element, &id) == .success, id != 0 else { return nil }
        if windowIDs.count > 256 { windowIDs.removeAll() }
        windowIDs[key] = id
        return id
    }

    private struct WindowKey: Hashable {
        let hash: UInt
        let pid: pid_t
    }

    private static var windowIDs: [WindowKey: CGWindowID] = [:]

    /// Put one of the bar's own panels into a Space.
    ///
    /// `canJoinAllSpaces` is not durable: add or remove a Space and the panel comes back a member of
    /// the Spaces it had at that moment — measured `[1]` while the display had `[1, 4]`, which is a bar
    /// that is missing on the desktop the user switched to. Setting the collection behaviour again is
    /// what usually repairs it; this is the belt to that braces, and the window server takes it for our
    /// own windows.
    static func join(_ window: CGWindowID, to space: UInt64?) {
        guard let space, space != 0, window != 0 else { return }
        // Only when it is not a member already: every join adds an entry, and a panel that belongs to
        // every Space already has nothing to gain from being added again every 0.3 s.
        guard !spaces(of: window).contains(space) else { return }
        _ = CGSAddWindowsToSpaces(CGSMainConnectionID(), [window] as CFArray, [space] as CFArray)
    }

    /// The Space a display is showing, by the id `NSScreen` reports.
    ///
    /// The window server names displays by UUID, so a display id has to be turned into one first. Joining
    /// a panel to the Space of *its own* display matters: adding it to another display's Space puts a
    /// window in a place with no screen behind it.
    static func currentSpace(of display: CGDirectDisplayID) -> UInt64? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
              let displays = CGSCopyManagedDisplaySpaces(CGSMainConnectionID()) as? [[String: Any]]
        else { return nil }
        let id = (CFUUIDCreateString(nil, uuid) as String?) ?? ""
        for entry in displays where (entry["Display Identifier"] as? String) == id {
            if let current = (entry["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int,
               current != 0 {
                return UInt64(current)
            }
        }
        return nil
    }

    /// The desktops a display has, in the order macOS numbers them, without the full-screen Spaces.
    ///
    /// A full-screen Space is a Space the system made for one window: it has a `type` of its own, it is
    /// not in the user's list, and drawing it in a pager would be a cell that appears and disappears.
    static func desktops(of display: CGDirectDisplayID) -> [UInt64] {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return [] }
        let id = (CFUUIDCreateString(nil, uuid) as String?) ?? ""
        guard let displays = CGSCopyManagedDisplaySpaces(CGSMainConnectionID()) as? [[String: Any]],
              let entry = displays.first(where: { ($0["Display Identifier"] as? String) == id }),
              let spaces = entry["Spaces"] as? [[String: Any]] else { return [] }
        return spaces.compactMap { space in
            guard (space["type"] as? Int ?? 99) == 0, let number = space["ManagedSpaceID"] as? Int,
                  number != 0 else { return nil }
            return UInt64(number)
        }
    }

    /// Switch a display to one of its desktops. True when the window server now says it is there.
    ///
    /// The private call the Dock itself uses; measured working from this process — the active Space
    /// changes within a few hundred milliseconds, which is why the answer is read back rather than
    /// taken from the return value (the call's own error code is not to be trusted: it has been
    /// observed returning 0 for a switch that happened and 3 for one that happened as well).
    static func switchTo(_ space: UInt64, on display: CGDirectDisplayID, wait: Bool = false) -> Bool {
        guard space != 0,
              let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return false }
        let id = (CFUUIDCreateString(nil, uuid) as String?) ?? ""
        _ = CGSManagedDisplaySetCurrentSpace(CGSMainConnectionID(), id as CFString, space)
        guard wait else { return true }
        for _ in 0..<40 {
            if active() == space { return true }
            usleep(50_000)
        }
        return active() == space
    }

    /// Whether a window belongs on the bar while the filter is on.
    ///
    /// - drawn: the window server has the window mapped. **Not** an answer about desktops: measured
    ///   here, `.optionOnScreenOnly` names every mapped window whichever Space it is on, so being
    ///   drawn cannot place a window, and this is only the benefit of the doubt for one whose Spaces
    ///   cannot be read
    /// - spaces: the desktops it lives on, as far as the window server will say; empty means unknown
    ///
    /// A window with no answer is kept: a minimized window belongs to the Space it was minimized on,
    /// and dropping it would take away the only way to bring it back.
    static func isOnActiveSpace(drawn: Bool, spaces: [UInt64], active: UInt64) -> Bool {
        if drawn { return true }
        if spaces.isEmpty { return true }
        return spaces.contains(active)
    }

    /// The windows that belong on the bar now. Anything this cannot place is left alone, so the worst
    /// case of a window server that will not answer is the bar as it was before the setting existed.
    static func onActiveSpace(_ windows: [TaskWindow]) -> [TaskWindow] {
        guard !windows.isEmpty, let active = active() else { return windows }
        let drawnNow = drawn()
        // A window id is stable while its window lives, but its hash can be reused by a new window of
        // the same application. Keep only the windows this poll saw.
        var live: Set<UInt> = []
        live.reserveCapacity(windows.count)
        for window in windows { live.insert(UInt(CFHash(window.element))) }
        windowIDs = windowIDs.filter { live.contains($0.key.hash) }

        return windows.filter { window in
            guard let id = windowID(of: window.element) else { return true }
            // Drawn means it is on the Space in front, which is the first thing `isOnActiveSpace`
            // answers — and asking the window server for its Spaces first was a round trip per window
            // for an answer that was then thrown away.
            if drawnNow.contains(id) { return true }
            return isOnActiveSpace(drawn: false, spaces: spaces(of: id), active: active)
        }
    }

    /// One of an application's windows, as the window server describes it: enough to tell a real
    /// window from a menu bar strip or a popover, and enough to say which desktops it lives on.
    struct Sheet {
        let pid: pid_t
        let layer: Int
        let side: CGFloat
        let spaces: [UInt64]
    }

    /// A window smaller than this is a popover, a shadow or a helper of no desktop.
    static let minimumSide: CGFloat = 40

    /// The applications among `pids` that have a real window, and that window is on another desktop.
    ///
    /// This is the question the tray cannot answer by itself: an application with nothing on this
    /// desktop is either running with no window at all — which is what the tray is for — or busy on
    /// another desktop, which is not the same thing. A window on a layer of its own, a menu bar strip,
    /// a popover, a window the window server cannot place, and one that also sits on this desktop
    /// (pinned to every desktop) all leave the application in the tray.
    static func onOtherDesktops(_ windows: [Sheet], among pids: Set<pid_t>, active: UInt64) -> Set<pid_t> {
        var found: Set<pid_t> = []
        for window in windows where pids.contains(window.pid) {
            guard window.layer == 0, window.side >= minimumSide, !window.spaces.isEmpty else { continue }
            guard !window.spaces.contains(active) else { continue }
            found.insert(window.pid)
        }
        return found
    }

    /// A window smaller than this cannot stand for the desktop in front: a menu bar strip, a popover,
    /// a palette and a tooltip are all on every desktop and say nothing about which one is being
    /// looked at.
    static let frontWindowSide: CGFloat = 200

    /// Whether the window on top is on the desktop the window server says is in front.
    ///
    /// The window server lists windows front to back, and the list is *not* filtered by Space:
    /// measured here, `.optionOnScreenOnly` names every mapped window, whichever desktop it is on, so
    /// being drawn says nothing and the Spaces have to be asked. The window on top is the answer — if
    /// its Spaces do not include the one in front, the screen is showing another desktop.
    ///
    /// `nil` when nothing in the list can stand for a desktop, or when the window server will not say
    /// which Spaces its windows are on: the caller then leaves the screen alone rather than acting on
    /// a guess.
    static func topWindowIsOn(_ active: UInt64, among windows: [Sheet], own: pid_t) -> Bool? {
        for window in windows where window.pid != own {
            guard window.layer == 0, window.side >= frontWindowSide else { continue }
            if window.spaces.isEmpty { return nil }
            return window.spaces.contains(active)
        }
        return nil
    }

    /// The same answer, asked of the window server: one list and one Spaces query, for a click rather
    /// than for a poll.
    static func frontWindowIsOnActiveDesktop() -> Bool? {
        guard let active = active(), let list = Occlusion.windowServerList() else { return nil }
        var sheets: [Sheet] = []
        for entry in list {
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  (entry[kCGWindowLayer as String] as? Int) == 0,
                  let number = entry[kCGWindowNumber as String] as? CGWindowID else { continue }
            let bounds = entry[kCGWindowBounds as String] as? [String: Any] ?? [:]
            let side = min(bounds["Width"] as? CGFloat ?? 0, bounds["Height"] as? CGFloat ?? 0)
            guard side >= frontWindowSide else { continue }
            sheets.append(Sheet(pid: pid, layer: 0, side: side, spaces: spaces(of: number)))
            // The top of the list decides; a handful of windows is already more than it takes.
            if sheets.count == 8 { break }
        }
        return topWindowIsOn(active, among: sheets, own: getpid())
    }

    /// Ask the window server about the windows of these applications, one call per window it names.
    static func sheets(among pids: Set<pid_t>) -> [Sheet] {
        guard !pids.isEmpty else { return [] }
        let list = CGWindowListCopyWindowInfo([.excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        var sheets: [Sheet] = []
        for entry in list {
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let number = entry[kCGWindowNumber as String] as? CGWindowID else { continue }
            let bounds = entry[kCGWindowBounds as String] as? [String: Any] ?? [:]
            let width = bounds["Width"] as? CGFloat ?? 0
            let height = bounds["Height"] as? CGFloat ?? 0
            // A popover, a menu bar strip or a window of no Space cannot name an application as
            // working elsewhere, and asking about them was a round trip each for nothing.
            let side = min(width, height)
            let qualifies = layer == 0 && side >= Self.minimumSide
            sheets.append(Sheet(pid: pid, layer: layer, side: side,
                                spaces: qualifies ? spaces(of: number) : []))
        }
        return sheets
    }

    /// The applications that have a window somewhere other than the desktop in front.
    static func onOtherDesktops(among pids: Set<pid_t>) -> Set<pid_t> {
        guard !pids.isEmpty, let active = active() else { return [] }
        return onOtherDesktops(sheets(among: pids), among: pids, active: active)
    }

    /// What the filter decides for each window, for `--dump`: the fields a bug report needs.
    static func report(_ windows: [TaskWindow]) -> String {
        let active = active()
        let drawnNow = drawn()
        var lines = ["\nspaces: active=\(active.map(String.init) ?? "?")"]
        // The one line that says whether the screen and the window server agree about where they are.
        if let inFront = frontWindowIsOnActiveDesktop() {
            lines.append("front: the window on top is on this desktop: \(inFront)")
        }
        for window in windows {
            guard let id = windowID(of: window.element) else {
                lines.append("[\(window.pid)] \(window.appName) — \(window.title) no window-server id, kept")
                continue
            }
            let spaces = spaces(of: id)
            let drawn = drawnNow.contains(id)
            let kept = active.map { isOnActiveSpace(drawn: drawn, spaces: spaces, active: $0) } ?? true
            lines.append("[\(window.pid)] \(window.appName) — \(window.title) id=\(id) "
                + "spaces=\(spaces) drawn=\(drawn) onBar=\(kept)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

@_silgen_name("CGSMainConnectionID")
private func CGSMainConnectionID() -> UInt32

@_silgen_name("CGSGetActiveSpace")
private func CGSGetActiveSpace(_ connection: UInt32) -> UInt64

@_silgen_name("CGSCopyManagedDisplaySpaces")
private func CGSCopyManagedDisplaySpaces(_ connection: UInt32) -> CFArray?

@_silgen_name("CGSAddWindowsToSpaces")
private func CGSAddWindowsToSpaces(_ connection: UInt32, _ windows: CFArray,
                                   _ spaces: CFArray) -> Int32

@_silgen_name("CGSManagedDisplaySetCurrentSpace")
private func CGSManagedDisplaySetCurrentSpace(_ connection: UInt32, _ display: CFString,
                                              _ space: UInt64) -> Int32

@_silgen_name("CGSCopySpacesForWindows")
private func CGSCopySpacesForWindows(_ connection: UInt32, _ mask: UInt32,
                                     _ windows: CFArray) -> CFArray?

/// Maps an Accessibility window to the window server's id for the same window.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement,
                                   _ id: UnsafeMutablePointer<CGWindowID>) -> AXError
