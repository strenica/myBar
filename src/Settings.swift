import Foundation
import Combine

/// Persisted preferences. One instance, shared: the panel reads them to decide geometry and
/// behaviour, the settings window writes them.
final class Settings: ObservableObject {
    static let shared = Settings()

    private enum Key {
        static let autoHide = "autoHide"
        static let keepOrder = "keepWindowOrder"
        static let barHeight = "barHeight"
        static let maxButtonWidth = "maxButtonWidth"
        static let showTitles = "showTitles"
        static let keepDisplayAwake = "keepDisplayAwake"
        static let iconSize = "iconSize"
        static let reserveSpace = "reserveSpace"
        static let hideInFullscreen = "hideInFullscreen"
        static let dodgeWindows = "dodgeWindows"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.autoHide: false,
            // Accessibility returns windows in front-to-back order, so without this the
            // button for the window you just clicked jumps to the front of the bar.
            Key.keepOrder: true,
            Key.barHeight: 40.0,
            Key.maxButtonWidth: 190.0,
            Key.showTitles: true,
            Key.keepDisplayAwake: false,
            Key.iconSize: 16.0,
            // Off by default: this restarts the Dock, so it is opt-in.
            Key.reserveSpace: false,
            // On by default: a bar over a fullscreen film is the complaint that produced it.
            Key.hideInFullscreen: true,
            // On by default: macOS gives the bar no reserved space, so it would otherwise cover
            // the bottom of every window that reaches the edge.
            Key.dodgeWindows: true
        ])
        autoHide = defaults.bool(forKey: Key.autoHide)
        keepOrder = defaults.bool(forKey: Key.keepOrder)
        barHeight = defaults.double(forKey: Key.barHeight)
        maxButtonWidth = defaults.double(forKey: Key.maxButtonWidth)
        showTitles = defaults.bool(forKey: Key.showTitles)
        keepDisplayAwake = defaults.bool(forKey: Key.keepDisplayAwake)
        iconSize = defaults.double(forKey: Key.iconSize)
        reserveSpace = defaults.bool(forKey: Key.reserveSpace)
        hideInFullscreen = defaults.bool(forKey: Key.hideInFullscreen)
        dodgeWindows = defaults.bool(forKey: Key.dodgeWindows)
    }

    @Published var autoHide: Bool {
        didSet { defaults.set(autoHide, forKey: Key.autoHide) }
    }

    /// Keep buttons where the user last saw them instead of following window z-order.
    @Published var keepOrder: Bool {
        didSet { defaults.set(keepOrder, forKey: Key.keepOrder) }
    }

    @Published var barHeight: Double {
        didSet { defaults.set(barHeight, forKey: Key.barHeight) }
    }

    @Published var maxButtonWidth: Double {
        didSet { defaults.set(maxButtonWidth, forKey: Key.maxButtonWidth) }
    }

    @Published var showTitles: Bool {
        didSet { defaults.set(showTitles, forKey: Key.showTitles) }
    }

    /// Window icon side in points. Buttons widen with it.
    @Published var iconSize: Double {
        didSet { defaults.set(iconSize, forKey: Key.iconSize) }
    }

    /// Squat in the strip the Dock reserves, so maximized windows stop at the bar instead of
    /// hiding their bottom edge under it. Restores the user's Dock settings when off.
    @Published var reserveSpace: Bool {
        didSet { defaults.set(reserveSpace, forKey: Key.reserveSpace) }
    }

    /// Step aside while a window sits on the bar, and come back when none does.
    @Published var dodgeWindows: Bool {
        didSet { defaults.set(dodgeWindows, forKey: Key.dodgeWindows) }
    }

    /// Step aside while an application fills the display, and come back when it does not.
    @Published var hideInFullscreen: Bool {
        didSet { defaults.set(hideInFullscreen, forKey: Key.hideInFullscreen) }
    }

    /// Also hold off display sleep while the wake state is on (`caffeinate -d` as well as `-i`).
    @Published var keepDisplayAwake: Bool {
        didSet { defaults.set(keepDisplayAwake, forKey: Key.keepDisplayAwake) }
    }
}
