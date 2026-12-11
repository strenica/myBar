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

    static func setBool(_ element: AXUIElement, _ name: String, _ value: Bool) {
        AXUIElementSetAttributeValue(element, name as CFString, value ? kCFBooleanTrue : kCFBooleanFalse)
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
    let element: AXUIElement
}

extension TaskWindow {
    /// Windows macOS reports as chrome rather than something the user can switch to.
    private static let skippedSubroles: Set<String> = ["AXSystemDialog", "AXPopup", "AXSheet"]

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
                guard let id = windowID(window) else { continue }
                if let subrole = AX.string(window, kAXSubroleAttribute), skippedSubroles.contains(subrole) { continue }

                let title = AX.string(window, kAXTitleAttribute) ?? ""
                let minimized = AX.bool(window, kAXMinimizedAttribute) ?? false
                let isFrontmost = (id == frontWindowID)
                // Untitled windows are the desktop, palettes and other chrome; keep them only
                // when minimized, so a minimized window can still be brought back.
                if title.isEmpty && !minimized && !isFrontmost { continue }

                result.append(TaskWindow(
                    id: id,
                    pid: app.processIdentifier,
                    title: title.isEmpty ? app.localizedName ?? "Untitled" : title,
                    appName: app.localizedName ?? "?",
                    icon: app.icon,
                    isMinimized: minimized,
                    isFrontmost: isFrontmost,
                    element: window
                ))
            }
        }
        return result
    }

    /// CFHash of an AX window element is stable for the lifetime of the window, so it
    /// doubles as the identity the bar diffs on between polls.
    private static func windowID(_ window: AXUIElement) -> UInt? {
        let role = AX.string(window, kAXRoleAttribute)
        guard role == kAXWindowRole as String else { return nil }
        let id = CFHash(window)
        return id == 0 ? nil : id
    }

    var isAlive: Bool { AX.string(element, kAXRoleAttribute) == kAXWindowRole as String }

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
            lines.append("[\(window.pid)] \(window.appName) — \(window.title) \(flags.isEmpty ? "" : "(\(flags))")")
        }
        return lines.joined(separator: "\n")
    }
}
