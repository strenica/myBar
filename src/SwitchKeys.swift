import AppKit

/// A desktop switch asked of the system, rather than of the window server.
///
/// `CGSManagedDisplaySetCurrentSpace` moves the display's Space and does not finish the move: measured
/// here, the desktop you came from stays drawn — three of its windows still on screen with their Spaces
/// still naming it, the front one clickable — and every lever a background process has leaves it that
/// way: a second press, `CGSManagedDisplaySetIsAnimating` around the call, adding the window to a Space
/// or removing it, hiding and unhiding the application, activating the new desktop's application,
/// raising the front window, and a key event posted at the HID level. The same measurement says the
/// system's own switch leaves nothing behind: 3 of 3 presses of "move a space" left no window of the
/// other desktop on screen at all.
///
/// So a switch is one press of the shortcut the user would press — ⌃→ or ⌃← — sent through System
/// Events. That costs an Automation permission the first time. The caller treats a refusal, or a
/// shortcut turned off in System Settings, as "the display did not move" and falls back to the window
/// server: a desktop that arrives imperfectly beats a click that does nothing.
enum SwitchKeys {
    /// Virtual key codes for the arrow keys, as `key code` in AppleScript numbers them.
    private static let rightArrow = 124
    private static let leftArrow = 123

    /// One press of "move a space". False when System Events refused or the script could not be built.
    static func move(forward: Bool) -> Bool {
        let key = forward ? rightArrow : leftArrow
        guard let script = NSAppleScript(source: "tell application \"System Events\" to key code \(key) using control down")
        else { return false }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        return error == nil
    }
}
