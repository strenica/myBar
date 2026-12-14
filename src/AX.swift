import AppKit
import ApplicationServices

enum AX {
    static var trusted: Bool { AXIsProcessTrusted() }

    /// The window server's own id for an Accessibility window.
    ///
    /// Neither side carries the other's identity, and a picture of a window needs the pairing:
    /// Accessibility knows the element, ScreenCaptureKit knows `CGWindowID`. `_AXUIElementGetWindow`
    /// answers it exactly. Pairing on frame and title — what this used to do — cannot: **two maximized
    /// windows of one application have the same frame**, and the window server's titles are truncated
    /// with an ellipsis (`strenica/myBar: A bar for macO…es every window its own button`), so the title
    /// never matched either and the panel drew the wrong window's picture. Measured on Helium with two
    /// windows: frame `0,33 1470x891` for both, exact ids 51 and 156, and the guess returned 156 twice.
    ///
    /// Private API, like `SystemHotKey` and `Spaces`: `nil` when a macOS stops exporting it, and the
    /// caller falls back to the guess.
    static func windowNumber(of element: AXUIElement) -> CGWindowID? {
        guard let ask = windowNumberFunction else { return nil }
        var number: CGWindowID = 0
        return ask(element, &number) == .success ? number : nil
    }

    /// Whether the exact pairing is available at all. False means every picture is back to the
    /// frame-and-title guess, which is the failure the tests cannot otherwise see: `windowNumber`
    /// answers `nil` for a window and for a macOS that stopped exporting the symbol alike.
    static var pairsExactly: Bool { windowNumberFunction != nil }

    private typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let windowNumberFunction: WindowNumber? = {
        // `ApplicationServices` re-exports it; the symbol lives in the HIToolbox half.
        guard let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY),
              let symbol = dlsym(handle, "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: WindowNumber.self)
    }()

    static func requestTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    static func attr(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? {
        attr(element, name) as? String
    }

    static func bool(_ element: AXUIElement, _ name: String) -> Bool? {
        attr(element, name) as? Bool
    }

    /// Reads several attributes in one round trip. Every AX call is a message to the target
    /// process, so this is what keeps the poll cheap as window and application counts grow.
    static func attributes(_ element: AXUIElement, _ names: [String]) -> [Any]? {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &values) == .success,
              let array = values as? [Any], array.count == names.count else { return nil }
        return array
    }

    static func setBool(_ element: AXUIElement, _ name: String, _ value: Bool) {
        AXUIElementSetAttributeValue(element, name as CFString, value ? kCFBooleanTrue : kCFBooleanFalse)
    }

    /// A window's rectangle in Accessibility coordinates, which put the origin at the top left of
    /// the main display — the same space `CGEvent.location` reports.
    static func frame(of window: AXUIElement) -> CGRect? {
        // Position and size in one round trip: measured 264 µs as two calls, 157 µs as one, and this
        // runs on every double-click and for every candidate window under the pointer.
        guard let values = attributes(window, [kAXPositionAttribute, kAXSizeAttribute]),
              values.count == 2 else { return nil }
        let position = values[0] as CFTypeRef
        let extent = values[1] as CFTypeRef
        guard CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(extent) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeBitCast(extent, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Moves, then resizes: an application that clamps its window to the old frame ignores a size
    /// the position has not made room for yet.
    static func setFrame(_ rect: CGRect, of window: AXUIElement) {
        var origin = rect.origin
        var size = rect.size
        if let value = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
        if let value = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
    }

    /// Moves a window without asking for a size.
    ///
    /// A drag sets only the position: the size does not change, and asking for a size the new
    /// position has not made room for yet is what makes an application clamp the move.
    static func setOrigin(_ point: CGPoint, of window: AXUIElement) {
        var origin = point
        if let value = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
    }

    /// Resizes a window without asking for a position.
    ///
    /// The half a resize write is: an edge that moves the origin as well as the size is two writes,
    /// and which one goes first is the resizer's business, not this function's.
    static func setSize(_ size: CGSize, of window: AXUIElement) {
        var extent = size
        if let value = AXValueCreate(.cgSize, &extent) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
    }

    /// Whether the window will take a size at all.
    ///
    /// A dialog, a palette, a window in a full-screen Space all refuse one. Asked once before a
    /// resize gesture is claimed, so a window that cannot be resized keeps the gesture it had.
    /// The timeout is set here because the answer is a round trip to the application, and a hung
    /// application must not stall the event tap that asked.
    static func canResize(_ window: AXUIElement) -> Bool {
        AXUIElementSetMessagingTimeout(window, 0.2)
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &settable) == .success
        else { return false }
        return settable.boolValue
    }

    /// The element under a point, the roles between it and its window, and that window.
    ///
    /// `AXUIElementCopyElementAtPosition` is a round trip to whichever application owns the point,
    /// so the timeout keeps a hung app from stalling the caller — here, the event tap.
    static func hitTest(at point: CGPoint) -> (hit: ZoomHit, window: AXUIElement)? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        var under: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &under) == .success,
              let hit = under else { return nil }

        // Read once: the walk below already has this element's role in hand.
        let hitRole = string(hit, kAXRoleAttribute) ?? ""
        var element = hit
        var role = hitRole
        var ancestors: [String] = []
        var seen: Set<UInt> = []
        // Web content nests appallingly deep — a window whose chrome is a page reports a stack of
        // groups dozens of levels high — so the walk is bounded by cycles rather than by a count.
        // The old 12-level limit made the same double-click work or do nothing depending on which
        // element the page happened to expose under the pointer.
        // Two round trips a level, deliberately: a batch of (role, parent) answers for the element in
        // hand, so the role it returns is the one already known — the walk advanced a level and kept
        // the old role, and the window was then found one element late: `frame(of:)` asked the
        // application for a frame and the double-click stopped being taken at all.
        for _ in 0..<128 {
            if role == kAXWindowRole as String {
                guard let frame = frame(of: element) else { return nil }
                return (ZoomHit(role: hitRole, ancestors: ancestors, point: point, window: frame), element)
            }
            ancestors.append(role)
            guard seen.insert(CFHash(element)).inserted else { break }
            guard let raw = attr(element, kAXParentAttribute) else { break }
            element = unsafeBitCast(raw, to: AXUIElement.self)
            role = string(element, kAXRoleAttribute) ?? ""
        }

        // No window up the tree: find it by geometry instead. The element tells us the process, and
        // the first of that application's windows (front to back) holding the point is the one. The
        // element is passed in: asking the system for what is under the pointer again was a second
        // round trip for an answer already in hand.
        guard let window = windowUnder(element, point: point), let frame = frame(of: window) else { return nil }
        return (ZoomHit(role: hitRole, ancestors: ancestors, point: point, window: frame), window)
    }

    /// Which of these applications have no window at all, by Accessibility's account.
    ///
    /// Asked of each application rather than read off the bar's own list: a palette or a preference
    /// panel the bar leaves out is still a window, and an application that keeps one has not closed
    /// everything. A process that has gone already answers nothing and is left out.
    static func withoutWindows(among pids: Set<pid_t>) -> Set<pid_t> {
        var empty: Set<pid_t> = []
        for pid in pids {
            guard let windows = attr(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement]
            else { continue }
            if windows.isEmpty { empty.insert(pid) }
        }
        return empty
    }

    /// The window an application has under a point, asked of the application rather than walked to.
    private static func windowUnder(_ element: AXUIElement, point: CGPoint) -> AXUIElement? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success else { return nil }
        guard let windows = attr(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement]
        else { return nil }
        for window in windows where frame(of: window)?.contains(point) == true { return window }
        return nil
    }
}

/// A running application with no window on the bar, for the tray at the right end.
struct TrayApp: Identifiable {
    let id: pid_t
    let name: String
    let bundleID: String?
    let icon: NSImage?
}

/// One button in the bar: one window, not one app.
struct TaskWindow: Identifiable {
    let id: UInt
    let pid: pid_t
    /// The application's bundle identifier, which is what a pin is stored as.
    let bundleID: String?
    let title: String
    let appName: String
    let icon: NSImage?
    let isMinimized: Bool
    let isFrontmost: Bool
    /// The window's frame in Accessibility coordinates, which put the origin at the top of the main
    /// display. `CGRect.null` when the window would not say, which keeps it out of no bar at all.
    let frame: CGRect
    let element: AXUIElement
}

extension TaskWindow {
    /// Windows macOS reports as chrome rather than something the user can switch to.
    private static let skippedSubroles: Set<String> = ["AXSystemDialog", "AXPopup", "AXSheet"]

    /// The running applications, kept between polls.
    ///
    /// Reading anything from an `NSRunningApplication` — `processIdentifier` included — is a
    /// LaunchServices round trip the first time, and `runningApplications` hands back new objects
    /// every call. Asking it once per tick therefore cost one round trip per application per tick.
    /// The set only changes when an application launches or quits, and both post a notification,
    /// so the objects are kept and re-read on those, with a slow safety net for anything missed.
    private static var apps: [NSRunningApplication] = []
    private static var appsFetchedAt = Date.distantPast
    private static var appsAreStale = true
    private static let appsLifetime: TimeInterval = 10

    /// The running applications that have no window on the bar: the tray's contents.
    ///
    /// Built from the same cached application list the poll uses, so this costs no LaunchServices
    /// round trips of its own.
    /// The tray is a pure function of the applications, what the bar covers, the pins and the Finder
    /// switch — and it was rebuilt from scratch on every poll, icons included, then thrown away by the
    /// caller's comparison unless a pid or a name had changed. An icon is 130-285 µs to read.
    private static var trayCache: (covered: Set<pid_t>, pinned: Set<String>, finder: Bool,
                                   generation: Int, apps: [TrayApp])?
    private static var trayGeneration = 0

    static func windowless(covered: Set<pid_t>, pinned: Set<String>, includeFinder: Bool) -> [TrayApp] {
        if let cache = trayCache, cache.covered == covered, cache.pinned == pinned,
           cache.finder == includeFinder, cache.generation == trayGeneration {
            return cache.apps
        }
        let built = buildWindowless(covered: covered, pinned: pinned, includeFinder: includeFinder)
        trayCache = (covered, pinned, includeFinder, trayGeneration, built)
        return built
    }

    private static func buildWindowless(covered: Set<pid_t>, pinned: Set<String>,
                                        includeFinder: Bool) -> [TrayApp] {
        // One pass over the cached facts, not three property reads per application: `pid`,
        // `bundleIdentifier` and `activationPolicy` on a fresh `NSRunningApplication` are each a
        // synchronous LaunchServices round trip, and `facts` already holds all three.
        let apps = runningApplications()
        var candidates: [Tray.Candidate] = []
        candidates.reserveCapacity(apps.count)
        var byPID: [pid_t: NSRunningApplication] = [:]
        byPID.reserveCapacity(apps.count)
        for app in apps {
            let known = facts(for: app)
            byPID[known.pid] = app
            candidates.append(Tray.Candidate(pid: known.pid, bundle: known.bundleID,
                                             isRegular: known.isRegular))
        }
        let chosen = Tray.visible(candidates,
                                  covered: covered,
                                  pinned: pinned,
                                  own: getpid(),
                                  includeFinder: includeFinder)
        return chosen.compactMap { pid in
            guard let app = byPID[pid] else { return nil }
            // The name comes from the same cache; only the icon is a real read, and only for the
            // handful of applications the tray actually shows.
            var known = facts(for: app)
            return TrayApp(id: pid,
                           name: known.name ?? "?",
                           bundleID: known.bundleID,
                           icon: icon(for: app, facts: &known))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Called by whoever observes launches and terminations.
    static func runningApplicationsChanged() {
        appsAreStale = true
        trayGeneration &+= 1
    }

    private static func icon(for app: NSRunningApplication, facts: inout AppFacts) -> NSImage? {
        if let icon = facts.icon { return icon }
        let icon = app.icon
        facts.icon = icon
        Self.facts[ObjectIdentifier(app)] = facts
        return icon
    }

    private static func runningApplications() -> [NSRunningApplication] {
        if appsAreStale || Date().timeIntervalSince(appsFetchedAt) > appsLifetime {
            apps = NSWorkspace.shared.runningApplications
            appsFetchedAt = Date()
            appsAreStale = false
            facts.removeAll()
            trayGeneration &+= 1
        }
        return apps
    }

    /// What the bar needs from an application rather than from one of its windows. Reading any of
    /// these is a LaunchServices round trip *every time*, and AppKit does not memoise it, so they
    /// are read once per application object and kept. Keyed by the object because those objects
    /// are held across polls; the one property that would identify them — `processIdentifier` —
    /// is itself a round trip.
    private struct AppFacts {
        let pid: pid_t
        let isRegular: Bool
        let name: String?
        /// What a pin is keyed on: a bundle identifier outlives the process, a pid does not.
        let bundleID: String?
        /// Loaded the first time one of this application's windows appears, so an application
        /// with nothing in the bar never keeps an icon alive.
        var icon: NSImage?
    }

    private static var facts: [ObjectIdentifier: AppFacts] = [:]

    private static func facts(for app: NSRunningApplication) -> AppFacts {
        let key = ObjectIdentifier(app)
        if let cached = facts[key] { return cached }
        let fresh = AppFacts(
            pid: app.processIdentifier,
            isRegular: app.activationPolicy == .regular,
            name: app.localizedName,
            bundleID: app.bundleIdentifier,
            icon: nil
        )
        facts[key] = fresh
        return fresh
    }

    /// Read together, in one IPC round trip per window. The frame comes along because a bar per
    /// display has to know which screen a window is on, and that is the only place it is cheap.
    private static let windowAttributes = [
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXTitleAttribute,
        kAXMinimizedAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute
    ]

    static func list(trusted: Bool = AX.trusted) -> [TaskWindow] {
        // The answer is already known by the caller that polls; asking the system again is a second
        // TCC call per tick for something that cannot have changed inside it.
        guard trusted else { return [] }
        let workspace = NSWorkspace.shared
        let frontmost = workspace.frontmostApplication

        let running = runningApplications()

        var frontWindowID: UInt?
        if let frontmost {
            let appElement = AXUIElementCreateApplication(frontmost.processIdentifier)
            if let focused = AX.attr(appElement, kAXFocusedWindowAttribute) {
                frontWindowID = CFHash(focused)
            }
        }

        var result: [TaskWindow] = []
        for app in running {
            var facts = facts(for: app)
            // Our own windows count: the settings window has to be reachable from the bar once
            // another application is in front of it. The bar's own panel never becomes it — it is
            // untitled and cannot become key, so the title rule below leaves it out.
            guard facts.isRegular || facts.pid == getpid() else { continue }
            let appElement = AXUIElementCreateApplication(facts.pid)
            // No messaging timeout here on purpose: at 250 ms a merely busy application answered "no
            // windows" for one poll, and a timed-out front window read made every button of that app
            // look unfocused — a click on the front window then brought it forward instead of sending
            // it away. The freeze it would bound is the rarer failure.
            guard let windows = AX.attr(appElement, kAXWindowsAttribute) as? [AXUIElement] else { continue }

            for window in windows {
                guard let values = AX.attributes(window, windowAttributes),
                      values[0] as? String == kAXWindowRole as String else { continue }

                // CFHash is stable for the lifetime of the window, so it doubles as the identity
                // the bar diffs on between polls.
                let id = CFHash(window)
                guard id != 0 else { continue }

                if let subrole = values[1] as? String, skippedSubroles.contains(subrole) { continue }

                let title = values[2] as? String ?? ""
                let minimized = values[3] as? Bool ?? false
                let isFrontmost = (id == frontWindowID)
                // Untitled windows are the desktop, palettes and other chrome; keep them only
                // when minimized, so a minimized window can still be brought back.
                if title.isEmpty && !minimized && !isFrontmost { continue }

                result.append(TaskWindow(
                    id: id,
                    pid: facts.pid,
                    bundleID: facts.bundleID,
                    title: title.isEmpty ? facts.name ?? "Untitled" : title,
                    appName: facts.name ?? "?",
                    icon: icon(for: app, facts: &facts),
                    isMinimized: minimized,
                    isFrontmost: isFrontmost,
                    frame: Self.frame(values[4], values[5]),
                    element: window
                ))
            }
        }
        return result
    }

    /// The frame out of the two `AXValue`s the poll read with everything else.
    ///
    /// Checked by type id rather than cast: a missing attribute arrives as `NSNull`, and a blind
    /// `unsafeBitCast` on that would be reading a rectangle out of the wrong object.
    private static func frame(_ position: Any, _ size: Any) -> CGRect {
        let positionRef = position as CFTypeRef
        let sizeRef = size as CFTypeRef
        guard CFGetTypeID(positionRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return .null }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(positionRef, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeBitCast(sizeRef, to: AXValue.self), .cgSize, &extent) else { return .null }
        return CGRect(origin: origin, size: extent)
    }

    /// What a click on this window's button means.
    enum Click {
        case focus
        case minimize
    }

    /// A click brings a window forward, except when it is the window you are already looking at: then
    /// it sends it away. A minimized window is always brought back — clicking it must never be the
    /// thing that keeps it hidden — and the whole toggle can be turned off.
    static func click(minimized: Bool, frontmost: Bool, clickToMinimize: Bool) -> Click {
        guard clickToMinimize else { return .focus }
        if minimized { return .focus }
        return frontmost ? .minimize : .focus
    }

    /// Do what a click on this window's button means.
    func clicked(clickToMinimize: Bool) {
        switch Self.click(minimized: isMinimized,
                          frontmost: isFrontmost,
                          clickToMinimize: clickToMinimize) {
        case .focus: focus()
        case .minimize: minimize()
        }
    }

    func focus() {
        // Our own window: `activate` on ourselves does not bring back a window that is behind
        // another application's, so it is ordered front by its title — the settings window is the
        // only titled window this application has.
        if pid == getpid() {
            NSApp.activate(ignoringOtherApps: true)
            if let match = NSApp.windows.first(where: { $0.isVisible && $0.title == title }) {
                match.makeKeyAndOrderFront(nil)
            }
            AX.setBool(element, kAXMainAttribute, true)
            return
        }
        if let app = NSRunningApplication(processIdentifier: pid) {
            app.activate()
        }
        if isMinimized {
            AX.setBool(element, kAXMinimizedAttribute, false)
        }
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        AX.setBool(element, kAXMainAttribute, true)
    }

    func minimize() {
        AX.setBool(element, kAXMinimizedAttribute, true)
    }

    func close() {
        guard let button = AX.attr(element, kAXCloseButtonAttribute) else { return }
        AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
    }

    static func dump() -> String {
        var lines = ["accessibility trusted: \(AX.trusted)"]
        let windows = list()
        lines.append("windows: \(windows.count)")
        for window in windows {
            let flags = [window.isFrontmost ? "front" : nil, window.isMinimized ? "min" : nil]
                .compactMap { $0 }.joined(separator: ",")
            lines.append("[\(window.pid)] \(window.appName) — \(window.title) \(flags.isEmpty ? "" : "(\(flags))")")
        }
        return lines.joined(separator: "\n")
    }
}
