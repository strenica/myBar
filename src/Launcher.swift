import AppKit
import CoreGraphics

/// One shortcut of the launcher: an application, the folder to open with it, and how many windows to
/// ask for.
///
/// A window of an application is a folder opened with it — that is the whole model. It is what makes
/// Terminal start in a directory and a Finder window show one, and it is why nothing here needs a
/// permission: LaunchServices opens the folder, the application makes the window, and this app only
/// asked.
struct LauncherEntry: Codable, Identifiable, Equatable {
    /// Kept so a row can be edited and removed without the list renumbering under the pointer.
    var id = UUID()
    /// The application, by bundle identifier — the way a pin names one.
    var bundleID: String
    /// The folder the window shows, or the directory a terminal starts in. Empty means home.
    var folder: String
    /// How many windows to ask for. One is the usual answer: a Finder window.
    var count: Int = 1
}

/// The launcher's arithmetic and its one effect.
///
/// Pure apart from `open`: the store's rules, the digits the chords are made of, and what a chord is
/// allowed to be can all be pinned down without a screen, which is why `Tests` can cover them.
enum Launcher {
    /// How many shortcuts there are: one Control-Option chord each, numbered 1 to 9.
    ///
    /// Nine because the chords are the digits and because a bar of more than nine icons is a Dock. A
    /// shortcut's chord is its place in the list, so nothing has to be chosen or stored for it.
    static let slots = 9

    /// The most windows one shortcut can ask for. Bounded so a hand-edited preferences file cannot ask
    /// for a hundred windows on one press.
    static let mostWindows = 6

    /// The digit row's key codes, one per slot: Control-Option-1 through Control-Option-9.
    ///
    /// Codes rather than characters: a `CGEvent` reports a key's code, and the layout decides which
    /// glyph that code types. On a keyboard where the digits need Shift, the chord is still the digit
    /// key — the one whose cap says 1.
    static let digits: [CGKeyCode] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    /// Exactly Control and Option. Command and Shift are somebody else's: Command-Control-Option-1
    /// belongs to the application in front, not to a launcher.
    static let flags: CGEventFlags = [.maskControl, .maskAlternate]

    /// The modifiers this app has an opinion about. Caps Lock and the function bit are not among them.
    private static let considered: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]

    /// Which slot a key and its modifiers are, or `nil` when they are not a launcher chord.
    static func slot(of key: CGKeyCode, flags: CGEventFlags) -> Int? {
        guard flags.intersection(considered) == Launcher.flags else { return nil }
        return digits.firstIndex(of: key)
    }

    /// What the chord of a slot is called, on the settings page and in a button's tooltip.
    static func chord(_ index: Int) -> String { "⌃⌥\(index + 1)" }

    /// The folder as a person writes it: `~` for home, and nothing for an entry that means home.
    static func shortened(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return "Home" }
        let home = NSHomeDirectory()
        guard expanded == home || expanded.hasPrefix(home + "/") else { return expanded }
        return "~" + expanded.dropFirst(home.count)
    }

    /// What to call a folder in a row: its own name, since the whole path does not fit beside a count.
    static func folderTitle(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return "Home" }
        return FileManager.default.displayName(atPath: expanded)
    }

    // MARK: the store

    /// What the store is allowed to hold: an application worth opening, a bounded count, and no more
    /// entries than there are chords.
    static func normalised(_ entries: [LauncherEntry]) -> [LauncherEntry] {
        entries.filter { !$0.bundleID.trimmingCharacters(in: .whitespaces).isEmpty }
            .prefix(slots)
            .map { entry in
                var entry = entry
                entry.count = min(max(entry.count, 1), mostWindows)
                return entry
            }
    }

    static func encode(_ entries: [LauncherEntry]) -> String {
        guard let data = try? JSONEncoder().encode(normalised(entries)) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The stored list, or nothing at all: a preferences file that has been edited by hand into
    /// nonsense leaves an empty module rather than a launch that throws.
    static func decode(_ json: String) -> [LauncherEntry] {
        guard let data = json.data(using: .utf8),
              let entries = try? JSONDecoder().decode([LauncherEntry].self, from: data) else { return [] }
        return normalised(entries)
    }

    /// The folder an entry opens. A path, with `~` honoured; empty or unreadable means home, because a
    /// window somewhere is better than a chord that does nothing.
    static func folder(_ path: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded.isEmpty ? NSHomeDirectory() : expanded)
    }

    // MARK: the effect

    /// Ask for the windows an entry names, and say whether the application was there to ask.
    ///
    /// LaunchServices, not AppleScript: a folder opened with an application makes the application's own
    /// window, so there is no Automation grant to ask for, no prompt on the first press and no scripting
    /// dictionary per application. One request per window, because a single request carrying the same
    /// folder twice is one window — measured on this machine: two and three identical URLs in one call
    /// opened one window each time, three separate calls to Terminal opened three.
    ///
    /// Finder is the exception, and it is Finder's rule, not this one's: a folder it already has a
    /// window for is brought forward instead of opened again, on whichever desktop that window sits. An
    /// editor that opens a folder per window, and Terminal, answer every request with a window.
    @discardableResult
    static func open(_ entry: LauncherEntry) -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.bundleID) else {
            return false
        }
        let folder = folder(entry.folder)
        for _ in 0..<max(1, entry.count) {
            let configuration = NSWorkspace.OpenConfiguration()
            // The chord exists to show a window: the application comes forward with it, which is also
            // what puts the new window on the desktop in front rather than on the one it left.
            configuration.activates = true
            NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: configuration,
                                    completionHandler: nil)
        }
        return true
    }

    // MARK: names and icons

    private static var names: [String: String] = [:]
    private static var icons: [String: NSImage] = [:]

    /// What a bundle is called, resolved once: `body` runs again on every publish while a page is open,
    /// and asking LaunchServices for every row each time is the round trip this avoids. A miss is
    /// remembered too — a bundle that has been moved would otherwise be searched for on every render.
    static func name(for bundleID: String) -> String {
        if let known = names[bundleID] { return known }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            names[bundleID] = bundleID
            return bundleID
        }
        let name = FileManager.default.displayName(atPath: url.path)
        names[bundleID] = name
        return name
    }

    /// The application's own icon, and a generic one for a bundle that is gone.
    static func icon(for bundleID: String) -> NSImage {
        if let known = icons[bundleID] { return known }
        let image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
        icons[bundleID] = image
        return image
    }
}

/// The launcher's half of the key tap: the chords it owns, and what they open.
///
/// The same tap as the switcher (`KeyTap`), at the session level, so a chord arrives whether or not an
/// application has a claim on the key — which is also why the editor in front never sees it. That is
/// the price of a global chord, and the reason the chords are Control-Option and a digit: nothing else
/// on the system asks for those, so nothing is taken away from anybody.
final class LauncherKeys {
    private let lock = NSLock()
    private var enabled = false
    private var entries: [LauncherEntry] = []
    /// The key whose press was taken, so its release is taken too and nobody sees half a chord.
    private var held: CGKeyCode?

    func configure(enabled: Bool, entries: [LauncherEntry]) {
        lock.lock()
        self.enabled = enabled
        self.entries = entries
        lock.unlock()
    }

    /// Same convention as the other rules: `nil` takes the event away from everything else.
    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        let key = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        lock.lock()
        let enabled = self.enabled
        let entries = self.entries
        let held = self.held
        lock.unlock()
        guard enabled else { return pass }

        switch type {
        case .keyDown:
            // A held chord is one window, not one per repeat: an autorepeat would open a window every
            // 30 ms, which is what a stuck key would look like.
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
                  let slot = Launcher.slot(of: key, flags: event.flags),
                  slot < entries.count else { return pass }
            let entry = entries[slot]
            lock.lock()
            self.held = key
            lock.unlock()
            DispatchQueue.main.async { Launcher.open(entry) }
            return nil

        case .keyUp:
            // Taken only for the press this tap swallowed: an ordinary "1" typed into an application is
            // none of this module's business.
            guard key == held else { return pass }
            lock.lock()
            self.held = nil
            lock.unlock()
            return nil

        default:
            return pass
        }
    }
}
