import Foundation

/// Reading and writing the whole preferences domain as one file.
///
/// Every setting, pin and arrangement the bar has lives in one `UserDefaults` domain,
/// `dev.mybar.app`, so the honest export is that domain rather than a hand-written list of keys that
/// would fall behind the settings the moment one is added.
///
/// It goes through `UserDefaults` rather than shelling out to `/usr/bin/defaults`, which was the first
/// cut and was wrong: `defaults import` writes the domain from another process, and this process's
/// cached copy of it does not change — so the reload straight afterwards read the old values back and
/// wrote them over the import. Measured on a running bar: importing a file without `showCup` left
/// `showCup = 0` and no cup, twice. `setPersistentDomain` is the same operation from inside, and the
/// object that is about to read the values is the one that wrote them.
///
/// The file is an ordinary XML plist, so `defaults import dev.mybar.app <file>` still reads it from a
/// terminal.
enum SettingsFile {
    static let domain = "dev.mybar.app"

    enum Failure: LocalizedError {
        case notADomain

        var errorDescription: String? {
            switch self {
            case .notADomain:
                return "That file is not a myBar settings file — it does not hold a dictionary of settings."
            }
        }
    }

    /// Write the stored domain to `url`, replacing anything already there.
    static func export(to url: URL) throws {
        var stored = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        // The remembered window frames are keyed on window identities, which mean nothing on another
        // machine. A file described as every setting, the pins and the arrangement should not carry
        // them either.
        stored.removeValue(forKey: ZoomTap.savedKey)
        let data = try PropertyListSerialization.data(fromPropertyList: stored, format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
    }

    /// Replace the stored domain with the contents of `url`.
    ///
    /// The caller reloads `Settings` afterwards; this writes the store, not the live object. The
    /// remembered frames are the one thing it does not replace: this Mac's are the ones that put its
    /// windows back, and restoring the defaults keeps them too.
    static func restore(from url: URL) throws {
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard var stored = plist as? [String: Any] else { throw Failure.notADomain }
        let defaults = UserDefaults.standard
        let frames = defaults.object(forKey: ZoomTap.savedKey)
        stored.removeValue(forKey: ZoomTap.savedKey)
        defaults.removePersistentDomain(forName: domain)
        defaults.setPersistentDomain(stored, forName: domain)
        if let frames { defaults.set(frames, forKey: ZoomTap.savedKey) }
    }
}
