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
        static let cover = "coverMode"
        static let barOpacity = "barOpacity"
        // Historic: "step aside when covered" as a boolean, under its first name. Read once to
        // migrate, then removed — two ways to say the same thing is how settings drift apart.
        static let legacyStepAside = "hideInFullscreen"
        static let doubleClickZoom = "doubleClickZoom"
        static let pinnedApps = "pinnedApps"
        static let pinColour = "pinColour"
        static let barOrder = "barOrder"
        static let groupByApp = "groupByApp"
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
        // The old boolean said "step aside while covered". Anything that was covered by a window
        // stood down; now the default is to draw over it, and the boolean decides the migration.
        if defaults.object(forKey: Key.cover) == nil {
            let steppedAside = (defaults.object(forKey: Key.legacyStepAside) as? Bool) ?? false
            defaults.set(steppedAside ? CoverMode.stepAside.rawValue : CoverMode.stayOnTop.rawValue,
                         forKey: Key.cover)
        }
        defaults.removeObject(forKey: Key.legacyStepAside)

        defaults.register(defaults: [
            Key.autoHide: false,
            // Accessibility returns windows in front-to-back order, so without this the
            // button for the window you just clicked jumps to the front of the bar.
            Key.keepOrder: true,
            Key.barHeight: 40.0,
            Key.maxButtonWidth: 190.0,
            Key.showTitles: true,
            // On by default: "keep the Mac awake" that lets the screen go black is not what anyone
            // presses the cup for. The setting stays for anyone who wants the display to sleep.
            Key.keepDisplayAwake: true,
            Key.pinnedApps: [String](),
            Key.pinColour: PinColour.fallback,
            Key.barOrder: [String](),
            // One button per window is the whole point of the bar, so the windows of one
            // application stay together unless the user asks for them to be separate.
            Key.groupByApp: true,
            Key.iconSize: 16.0,
            // Draw over a window that slides onto the bar, rather than disappearing under it.
            // A fullscreen Space and a video fullscreen still take the bar away.
            Key.cover: CoverMode.stayOnTop.rawValue,
            Key.barOpacity: 1.0,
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
        cover = CoverMode(rawValue: defaults.string(forKey: Key.cover) ?? "") ?? .stayOnTop
        barOpacity = defaults.double(forKey: Key.barOpacity)
        doubleClickZoom = defaults.bool(forKey: Key.doubleClickZoom)
        let storedPins = defaults.stringArray(forKey: Key.pinnedApps) ?? []
        pinnedApps = storedPins
        pinColour = defaults.string(forKey: Key.pinColour) ?? PinColour.fallback
        // Before the order became the user's, the bar drew the pins first and everything else in
        // first-sight order. A bar that has never been dragged keeps that arrangement: the pins go
        // where they already were, and from the first drag on, `barOrder` is the whole answer.
        barOrder = defaults.stringArray(forKey: Key.barOrder) ?? storedPins
        groupByApp = defaults.object(forKey: Key.groupByApp) as? Bool ?? true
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

    /// What the bar does while a window is drawn over its strip.
    @Published var cover: CoverMode {
        didSet { defaults.set(cover.rawValue, forKey: Key.cover) }
    }

    /// Opacity of the bar's background. Below 1 the windows behind it show through.
    @Published var barOpacity: Double {
        didSet { defaults.set(barOpacity, forKey: Key.barOpacity) }
    }

    /// Take the title-bar double-click before the window zooms, so it stops at the bar instead of
    /// covering it. Only the double-click: the green button and edge-drag tiling still go to the
    /// screen edge, where the bar steps aside.
    @Published var doubleClickZoom: Bool {
        didSet { defaults.set(doubleClickZoom, forKey: Key.doubleClickZoom) }
    }

    /// Bundle identifiers of the applications that keep a place in the bar, left to right, whether
    /// or not they are running.
    @Published var pinnedApps: [String] {
        didSet { defaults.set(pinnedApps, forKey: Key.pinnedApps) }
    }

    /// The colour a pinned application's button is drawn in, as `#RRGGBB`.
    @Published var pinColour: String {
        didSet { defaults.set(pinColour, forKey: Key.pinColour) }
    }

    /// The bar, left to right, as the bundle identifiers of the applications in their places. Set by
    /// dragging a button, never by pinning one: a pin keeps the place it already had.
    @Published var barOrder: [String] {
        didSet { defaults.set(barOrder, forKey: Key.barOrder) }
    }

    /// Whether the windows of one application share a place in the bar, or each gets its own.
    @Published var groupByApp: Bool {
        didSet { defaults.set(groupByApp, forKey: Key.groupByApp) }
    }

    /// Also hold off display sleep while the wake state is on (`caffeinate -d` as well as `-i`).
    /// On by default — without it the screen turns off on the system's own timer.
    @Published var keepDisplayAwake: Bool {
        didSet { defaults.set(keepDisplayAwake, forKey: Key.keepDisplayAwake) }
    }
}
