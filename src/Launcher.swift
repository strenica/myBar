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
    /// The folder the window shows, or the directory a terminal starts in. Empty means home. Ignored
    /// when `url` is set: an entry opens either a folder or an address, and the address wins because it
    /// is the one that was typed on purpose.
    var folder: String
    /// How many windows to ask for. One is the usual answer: a Finder window.
    var count: Int = 1
    /// A web address to open with the application instead of a folder. Set means the entry is an
    /// address: `google.com` grows an `https://` when it is opened, and the folder above is left alone.
    var url: String?
    /// Ask the application for a window rather than a tab: passed as `--new-window` with a request for a
    /// new instance, which is how the Chromium browsers (Helium, Chrome, Brave, Edge) answer it. Off for
    /// everything that would not understand it.
    var newWindow: Bool?
    /// The key this shortcut listens for, and the modifiers held with it. Absent means the shortcut is
    /// still on the chord its place gives it — Control-Option and its number — which is what an entry
    /// written before the chord was the user's reads as.
    var keyCode: Int?
    var modifiers: UInt64?
}

/// The key and the modifiers one shortcut listens for.
struct LauncherChord: Equatable {
    let key: CGKeyCode
    let modifiers: CGEventFlags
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

    /// The chord an entry listens for: the one recorded on the settings page, or the one its place
    /// gives it.
    static func chord(for entry: LauncherEntry, at index: Int) -> LauncherChord {
        guard let stored = entry.keyCode else {
            let digit = digits[min(max(index, 0), digits.count - 1)]
            return LauncherChord(key: digit, modifiers: Launcher.flags)
        }
        let stored_flags = CGEventFlags(rawValue: entry.modifiers ?? Launcher.flags.rawValue)
        return LauncherChord(key: CGKeyCode(clamping: stored),
                             modifiers: stored_flags.intersection(considered))
    }

    /// Whether a key is this chord: the same key, and exactly these modifiers. Caps Lock and the
    /// function bit are not modifiers here, and a chord pressed with one of them still counts.
    static func matches(_ chord: LauncherChord, key: CGKeyCode, flags: CGEventFlags) -> Bool {
        key == chord.key && flags.intersection(considered) == chord.modifiers
    }

    /// A chord as a person writes one: the modifiers in Apple's order, then the key.
    static func title(_ chord: LauncherChord) -> String {
        var out = ""
        if chord.modifiers.contains(.maskControl) { out += "⌃" }
        if chord.modifiers.contains(.maskAlternate) { out += "⌥" }
        if chord.modifiers.contains(.maskShift) { out += "⇧" }
        if chord.modifiers.contains(.maskCommand) { out += "⌘" }
        return out + keyName(chord.key)
    }

    /// What a key is called. The name comes from the layout, through AppKit, so the chord is labelled
    /// with the key that types that character on this keyboard rather than with a position.
    static func keyName(_ key: CGKeyCode) -> String {
        switch key {
        case 36: return "↩"
        case 48: return "⇥"
        case 49: return "Space"
        case 51: return "⌫"
        case 53: return "Esc"
        case 117: return "⌦"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default:
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
                  let name = NSEvent(cgEvent: event)?.charactersIgnoringModifiers,
                  !name.isEmpty else { return "Key \(key)" }
            return name.uppercased()
        }
    }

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

    /// The address an entry opens, or `nil` when it opens a folder.
    ///
    /// A bare host grows `https://`: typing `google.com` should work, and there is no scheme it could
    /// mean. Anything with a scheme of its own is left as it is, so `mailto:` and `http://` behave.
    static func address(_ text: String?) -> URL? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil { return url }
        return URL(string: "https://" + trimmed)
    }

    /// The address as a row and a tooltip write it: without the `https://` nobody typed.
    static func shortenedAddress(_ address: String) -> String {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        return text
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
    /// window, so there is no Automation grant to ask for and no scripting dictionary per application.
    /// One request per window, because a single request carrying the same folder twice is one window —
    /// measured on this machine: two and three identical URLs in one call opened one window each time,
    /// three separate calls to Terminal opened three.
    ///
    /// Everything except Finder answers with a new window on the desktop in front. Finder is the
    /// exception and it is Finder's rule: a folder it already has a window for is brought forward
    /// instead, on whichever desktop that window sits — so the second press of the same shortcut moves
    /// the display to the first window rather than opening one. `FinderWindow` is the way round it.
    @discardableResult
    static func open(_ entry: LauncherEntry) -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.bundleID) else {
            return false
        }
        // An address is what the entry was made for, even when the field is still empty — a row that
        // opened the home folder in a browser because nothing had been typed yet would be a surprise.
        if entry.url != nil {
            guard let address = address(entry.url) else { return false }
            for _ in 0..<max(1, entry.count) {
                open(address, with: app, newWindow: entry.newWindow ?? false)
            }
            return true
        }
        let folder = folder(entry.folder)
        if entry.bundleID == FinderWindow.bundleID {
            for _ in 0..<max(1, entry.count) { FinderWindow.open(folder) }
            return true
        }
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

    /// One address, in the application's own window or in a tab.
    ///
    /// A plain open is the system's own: measured on Helium, an address handed to a running browser is a
    /// tab in the window in front, and no window is created. `--new-window` with a new instance is the
    /// Chromium way of saying "a window, please" — the second instance hands its arguments to the running
    /// browser and leaves, which is why the count is still one process afterwards. Measured the same way:
    /// four windows before, five after, one of them the address.
    private static func open(_ address: URL, with app: URL, newWindow: Bool) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        if newWindow {
            configuration.arguments = ["--new-window", address.absoluteString]
            configuration.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: app, configuration: configuration,
                                               completionHandler: nil)
        } else {
            NSWorkspace.shared.open([address], withApplicationAt: app, configuration: configuration,
                                    completionHandler: nil)
        }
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

/// A new Finder window on the desktop in front, for a folder Finder may already be showing.
///
/// Both obvious paths were measured on this machine, and each fails exactly one half of what a launcher
/// needs. `NSWorkspace.open` puts the window on the display's own desktop — but a folder Finder already
/// has a window for is answered with that window, on whichever desktop it sits, so the second press of
/// the same shortcut moves the display instead of opening anything. `tell application "Finder" to make
/// new Finder window` does make a second window — and makes it on Finder's own desktop, taking the
/// display there with it.
///
/// What lands here is a folder nobody is showing: open it, and the window is made on this desktop;
/// then point that window at the real folder, which changes what it shows without moving it. Measured:
/// the runway window arrived on the front desktop, `set target` left it there, and the display did not
/// move.
///
/// The price is an Automation grant for Finder — asked once, on the first press — and a fraction of a
/// second in which the window shows the empty runway folder before it is pointed at the real one.
enum FinderWindow {
    static let bundleID = "com.apple.finder"

    /// How many empty folders the windows are made on, rotated so that two presses in quick succession
    /// do not name the same one: the second would be answered with the first one's window.
    private static let runways = 8
    private static var nextRunway = 0
    /// One at a time, off the main thread: the first press raises the Automation prompt, and a script
    /// running on the main thread behind that prompt is a bar that cannot be clicked until it is
    /// answered. `NSAppleScript` is not safe to share, so each call makes its own.
    private static let queue = DispatchQueue(label: "myBar.finder-windows")

    /// One new window showing `folder`.
    static func open(_ folder: URL) {
        let runway = self.runway()
        do { try FileManager.default.createDirectory(at: runway, withIntermediateDirectories: true) }
        catch { return }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([runway], withApplicationAt: app, configuration: configuration) { _, _ in
            navigate(runway, to: folder)
        }
    }

    private static func runway() -> URL {
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("myBar", isDirectory: true)
        let name = "launch-\(nextRunway % runways)"
        nextRunway += 1
        return cache.appendingPathComponent(name, isDirectory: true)
    }

    /// Point the runway's window at the folder that was asked for, retrying a few times: the window is
    /// made by another process a moment after the open is answered.
    private static func navigate(_ runway: URL, to folder: URL, attempt: Int = 0) {
        queue.async {
            let script = NSAppleScript(source: """
            tell application "Finder"
                set theWindow to first window whose name is "\(escape(runway.lastPathComponent))"
                set target of theWindow to (POSIX file "\(escape(folder.path))" as alias)
            end tell
            """)
            var error: NSDictionary?
            script?.executeAndReturnError(&error)
            guard error != nil, attempt < 6 else { return }
            queue.asyncAfter(deadline: .now() + 0.08) {
                navigate(runway, to: folder, attempt: attempt + 1)
            }
        }
    }

    /// A path inside an AppleScript string literal.
    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

/// The launcher's half of the key tap: the chords it owns, and what they open.
///
/// The same tap as the switcher (`KeyTap`), at the session level, so a chord arrives whether or not an
/// application has a claim on the key — which is also why the editor in front never sees it. That is
/// the price of a global chord, and the reason a chord belongs to the entry: ⌘E can be a launcher's,
/// and then ⌘E is the launcher's everywhere, Use Selection for Find included. The default for a new
/// entry is Control-Option and its number, which nothing on the system asks for.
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
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return pass }
            // The first entry whose chord this is: two rows on one chord is the settings page's
            // problem to show, and the tap's to resolve the same way every time.
            guard let entry = entries.enumerated().first(where: { index, entry in
                Launcher.matches(Launcher.chord(for: entry, at: index), key: key, flags: event.flags)
            })?.element else { return pass }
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
