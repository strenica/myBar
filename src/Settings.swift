import Foundation
import Combine

/// Persisted preferences. One instance, shared: the panel reads `autoHide` to decide whether it
/// may hide at all, the menu writes it.
final class Settings: ObservableObject {
    static let shared = Settings()

    private enum Key {
        static let autoHide = "autoHide"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Visible by default: a bar that hides itself before the user has touched it reads as
        // broken, not as tidy.
        defaults.register(defaults: [Key.autoHide: false])
        autoHide = defaults.bool(forKey: Key.autoHide)
    }

    @Published var autoHide: Bool {
        didSet { defaults.set(autoHide, forKey: Key.autoHide) }
    }
}
