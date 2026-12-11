import AppKit
import ApplicationServices

enum AX {
    static var trusted: Bool { AXIsProcessTrusted() }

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

    static func setSize(_ element: AXUIElement, _ size: CGSize) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
    }

    /// AX hands frames back as `AXValue` boxes, one for the position and one for the size.
    static func point(_ value: Any?) -> CGPoint? {
        guard let value, CFGetTypeID(value as CFTypeRef) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    static func size(_ value: Any?) -> CGSize? {
        guard let value, CFGetTypeID(value as CFTypeRef) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }
}

/// One button in the bar: one window, not one app.
struct TaskWindow: Identifiable {
    let id: UInt
    let pid: pid_t
    let title: String
    let appName: String
    let icon: NSImage?
    let isMinimized: Bool
    let isFrontmost: Bool
    /// Top-left and size in the accessibility space (origin at the primary display's top-left,
    /// y growing downwards), or nil when the window does not report them.
    let frame: CGRect?
    let element: AXUIElement
}

extension TaskWindow {
    /// Windows macOS reports as chrome rather than something the user can switch to.
    private static let skippedSubroles: Set<String> = ["AXSystemDialog", "AXPopup", "AXSheet"]

    /// Read together, in one IPC round trip per window.
    private static let windowAttributes = [
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXTitleAttribute,
        kAXMinimizedAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute
    ]

    static func list() -> [TaskWindow] {
        guard AX.trusted else { return [] }
        let workspace = NSWorkspace.shared
        let frontmost = workspace.frontmostApplication

        var frontWindowID: UInt?
        if let frontmost {
            let appElement = AXUIElementCreateApplication(frontmost.processIdentifier)
            if let focused = AX.attr(appElement, kAXFocusedWindowAttribute) {
                frontWindowID = CFHash(focused)
            }
        }

        var result: [TaskWindow] = []
        for app in workspace.runningApplications where app.activationPolicy == .regular {
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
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

                var frame: CGRect?
                if let origin = AX.point(values[4]), let size = AX.size(values[5]) {
                    frame = CGRect(origin: origin, size: size)
                }

                result.append(TaskWindow(
                    id: id,
                    pid: app.processIdentifier,
                    title: title.isEmpty ? app.localizedName ?? "Untitled" : title,
                    appName: app.localizedName ?? "?",
                    icon: app.icon,
                    isMinimized: minimized,
                    isFrontmost: isFrontmost,
                    frame: frame,
                    element: window
                ))
            }
        }
        return result
    }

    func focus() {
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
            let frame = window.frame.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "no frame"
            lines.append("[\(window.pid)] \(window.appName) — \(window.title) \(frame) \(flags.isEmpty ? "" : "(\(flags))")")
        }
        return lines.joined(separator: "\n")
    }
}
