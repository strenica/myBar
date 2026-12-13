import Foundation

/// The system's own symbolic hotkeys, by the private switch that turns one of them off.
///
/// ⌘⇥ is symbolic hotkey **1**. Found by disabling the enabled ids one at a time until the Dock's
/// switcher stopped opening — it is not in `com.apple.symbolichotkeys`, has no row in Keyboard
/// Shortcuts, and cannot be taken away by consuming the key in an event tap: measured, the Dock's
/// panel opens anyway. Turning the hotkey itself off is the only thing that works.
///
/// Private API, like the SkyLight calls `Spaces.swift` already makes. The state lives in the window
/// server for the session — nothing is written to disk and it does not survive a logout — but it does
/// outlive this process, so every way out of the app puts it back: module off, chord changed, quit,
/// and the `--enable-app-switcher` flag the uninstall script runs before deleting the app.
enum SystemHotKey {
    static let appSwitcher: Int32 = 1

    private typealias IsEnabled = @convention(c) (Int32) -> Bool
    private typealias SetEnabled = @convention(c) (Int32, Bool) -> Int32

    private static let functions: (isEnabled: IsEnabled, setEnabled: SetEnabled)? = {
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        guard let handle = dlopen(path, RTLD_LAZY),
              let isOn = dlsym(handle, "CGSIsSymbolicHotKeyEnabled"),
              let setOn = dlsym(handle, "CGSSetSymbolicHotKeyEnabled") else { return nil }
        return (unsafeBitCast(isOn, to: IsEnabled.self), unsafeBitCast(setOn, to: SetEnabled.self))
    }()

    /// False when the private symbols are gone — a macOS that stops exporting them. The caller keeps
    /// working, it just cannot take ⌘⇥.
    static var available: Bool { functions != nil }

    static func isEnabled(_ id: Int32) -> Bool? {
        functions?.isEnabled(id)
    }

    static func setEnabled(_ id: Int32, _ on: Bool) {
        _ = functions?.setEnabled(id, on)
    }
}
