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
        // Historic key name: renamed in the UI when the rule widened from "fullscreen" to
        // "anything drawn over the strip". Kept so a stored preference survives the change.
        static let stepAside = "hideInFullscreen"
        static let doubleClickZoom = "doubleClickZoom"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Keys left behind by the Dock-strip borrowing that was removed. Nothing reads them any
        // more, and a stale `reserveSpace = 1` misleads whoever inspects the domain next.
        for stale in ["reserveSpace", "dockSettingsSaved", "dockSavedAutohide", "dockSavedTilesize"]
        where defaults.object(forKey: stale) != nil {
            defaults.removeObject(forKey: stale)
        }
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
            // On by default: a bar over a fullscreen film is the complaint that produced it.
            Key.stepAside: true,
            // Also on by default: without it a title-bar double-click zooms a window over the bar.
            Key.doubleClickZoom: true
        ])
        autoHide = defaults.bool(forKey: Key.autoHide)
        keepOrder = defaults.bool(forKey: Key.keepOrder)
        barHeight = defaults.double(forKey: Key.barHeight)
        maxButtonWidth = defaults.double(forKey: Key.maxButtonWidth)
        showTitles = defaults.bool(forKey: Key.showTitles)
        keepDisplayAwake = defaults.bool(forKey: Key.keepDisplayAwake)
        iconSize = defaults.double(forKey: Key.iconSize)
        stepAside = defaults.bool(forKey: Key.stepAside)
        doubleClickZoom = defaults.bool(forKey: Key.doubleClickZoom)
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

    /// Stand down while a window is drawn over the bar's strip, and come back when it is clear.
    /// Only the Dock can reserve screen space, so this is how the bar keeps out of the way of a
    /// film, a fullscreen Space, or a window zoomed to the bottom edge.
    @Published var stepAside: Bool {
        didSet { defaults.set(stepAside, forKey: Key.stepAside) }
    }

    /// Take the title-bar double-click before the window zooms, so it stops at the bar instead of
    /// covering it. Only the double-click: the green button and edge-drag tiling still go to the
    /// screen edge, where the bar steps aside.
    @Published var doubleClickZoom: Bool {
        didSet { defaults.set(doubleClickZoom, forKey: Key.doubleClickZoom) }
    }

    /// Also hold off display sleep while the wake state is on (`caffeinate -d` as well as `-i`).
    @Published var keepDisplayAwake: Bool {
        didSet { defaults.set(keepDisplayAwake, forKey: Key.keepDisplayAwake) }
    }
}
