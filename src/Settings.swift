import CoreGraphics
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
        static let appVolume = "appVolume"
        static let appVolumeLevels = "appVolumeLevels"
        static let showVolumeItem = "showVolumeItem"
        static let keepDisplayAwake = "keepDisplayAwake"
        static let iconSize = "iconSize"
        static let cover = "coverMode"
        static let barOpacity = "barOpacity"
        // Historic: "step aside when covered" as a boolean, under its first name. Read once to
        // migrate, then removed — two ways to say the same thing is how settings drift apart.
        static let legacyStepAside = "hideInFullscreen"
        static let doubleClickZoom = "doubleClickZoom"
        static let windowMove = "windowMove"
        static let windowMoveModifiers = "windowMoveModifiers"
        // Historic: the chord as one of three names. Read once to migrate, then removed — a second
        // way to say the same thing is how settings drift apart.
        static let windowMoveChord = "windowMoveChord"
        static let windowMoveReach = "windowMoveReach"
        static let windowMoveFocus = "windowMoveFocus"
        static let windowResize = "windowResize"
        static let pager = "pager"
        static let pagerInstant = "pagerInstant"
        static let launcher = "launcher"
        static let launchers = "launchers"
        static let barModules = "barModules"
        static let hiddenModules = "hiddenModules"
        static let desktopOrder = "desktopOrder"
        static let switcher = "switcher"
        static let switcherChord = "switcherChord"
        static let switcherStyle = "switcherStyle"
        static let switcherOrder = "switcherOrder"
        static let switcherEntries = "switcherEntries"
        static let pinnedApps = "pinnedApps"
        static let pinColour = "pinColour"
        static let barOrder = "barOrder"
        static let groupByApp = "groupByApp"
        static let cornerRadius = "cornerRadius"
        static let buttonSpacing = "buttonSpacing"
        static let barColour = "barColour"
        static let accentColour = "accentColour"
        static let showCup = "showCup"
        static let showGear = "showGear"
        static let clickToMinimize = "clickToMinimize"
        static let showTray = "showTray"
        static let trayIncludesFinder = "trayIncludesFinder"
        static let trayCollapsed = "trayCollapsed"
        static let stayOverFullScreen = "stayOverFullScreen"
        static let showThumbnails = "showThumbnails"
        static let thumbnailDelay = "thumbnailDelay"
        static let quitWhenLastWindowCloses = "quitWhenLastWindowCloses"
        static let titleSize = "titleSize"
        static let minButtonWidth = "minButtonWidth"
        static let highContrast = "highContrast"
        static let largeControls = "largeControls"
        static let followSystemAccessibility = "followSystemAccessibility"
        static let currentSpaceOnly = "currentSpaceOnly"
        static let allDisplays = "allDisplays"
        static let perDisplayRows = "perDisplayRows"
    }

    /// Every default in one place: what is registered with the defaults domain, and what "restore the
    /// defaults" puts back. Two lists would drift apart.
    private static let registered: [String: Any] = [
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
            Key.cornerRadius: 5.0,
            Key.buttonSpacing: 4.0,
            // Empty means "the system's own": the bar colour follows the window background and the
            // focused button follows the accent, until the user picks something.
            Key.barColour: "",
            Key.accentColour: "",
            Key.showCup: true,
            Key.showGear: true,
            // Clicking the window you are already looking at sends it away, the way a Dock tile does.
            Key.clickToMinimize: true,
            // A running app with no window sits at the right end rather than being invisible.
            Key.showTray: true,
            Key.trayIncludesFinder: false,
            // The tray as icons until asked for as a menu: one more button is cheaper to understand
            // than a menu that has to be opened to see whether anything is in it.
            Key.trayCollapsed: false,
            Key.quitWhenLastWindowCloses: false,
            // Off until asked for: the picture needs Screen Recording, and a permission prompt on
            // first launch for something the user did not ask to see is a bad trade.
            Key.stayOverFullScreen: false,
            Key.showThumbnails: false,
            Key.thumbnailDelay: 0.6,
            Key.titleSize: 11.0,
            Key.minButtonWidth: 28.0,
            Key.highContrast: false,
            Key.largeControls: false,
            Key.followSystemAccessibility: true,
            // Off: an application working on another desktop keeps its icon in the tray, one click
            // from the desktop it is on. On, the bar describes the desktop in front and nothing else,
            // so that icon goes too — see Spaces.
            Key.currentSpaceOnly: false,
            // Off: one bar, on the display it was launched on. On, every display gets the same bar —
            // every window's button, wherever the window is, which is what a taskbar does.
            Key.allDisplays: false,
            // On: a bar per display is about its own screen. A no-op with one display, where every
            // window is on it anyway.
            Key.perDisplayRows: true,
            Key.iconSize: 16.0,
            // Off: a module that takes an application's sound and re-renders it is one the user turns
            // on, never one that is on at launch. The levels are content, like pins: they stay.
            Key.appVolume: false,
            Key.appVolumeLevels: [String: Double](),
            // Off: nothing in the menu bar until it is asked for.
            Key.showVolumeItem: false,
            // Draw over a window that slides onto the bar, rather than disappearing under it.
            // A fullscreen Space and a video fullscreen still take the bar away.
            Key.cover: CoverMode.stayOnTop.rawValue,
            Key.barOpacity: 1.0,
            // Also on by default: without it a title-bar double-click zooms a window over the bar.
            Key.doubleClickZoom: true,
            // Off: it takes a gesture system-wide, and a switch nobody asked for that swallows
            // Option-drag in Terminal and Figma is the kind of thing that gets an app deleted.
            Key.windowMove: false,
            Key.windowMoveModifiers: Int(MoveChord.optionShift.flags.rawValue),
            Key.windowMoveReach: MoveReach.content.rawValue,
            // On: the press a drag swallows is the click that would have raised the window, and a
            // window dragged about behind another one is not what a drag was asked for.
            Key.windowMoveFocus: true,
            // On, and only ever with the chord held: it is part of the window module, so switching the
            // module on gets both gestures, and a right-button press without the chord is untouched.
            Key.windowResize: true,
            // Off: a pager is a thing you ask for. On a Mac with one desktop it would draw a single cell
            // and say nothing.
            Key.pager: false,
            // Off: the instant switch is the window server call that leaves the desktop you came from
            // drawn on the screen. The animated one is the system's own transition, which costs half a
            // second and leaves nothing behind — the trade is the user's to make.
            Key.pagerInstant: false,
            // Off, with nothing to open: a shortcut that takes a key from every application is exactly
            // the kind of thing nobody should discover because an update turned it on.
            Key.launcher: false,
            // The shortcuts as JSON: an entry is an application, a folder and a count, and a list of
            // them is not something a preferences dictionary spells out in three parallel arrays.
            Key.launchers: "[]",
            // The order the bar's own modules are drawn in, left to right, before the window buttons.
            Key.barModules: ["pager"],
            // The modules taken off the bar itself. A drawing decision, not a switch: a hidden module is
            // still on, and a launcher hidden here still owns its chords.
            Key.hiddenModules: [String](),
            // The desktop cells in the pager, pinned by Space id: empty until the pager has seen the
            // desktops once, and then never reordered under the user's pointer.
            Key.desktopOrder: [Int](),
            // Off: it takes ⌘⇥ away from the Dock, and nobody should discover that by accident.
            Key.switcher: false,
            // Option-Tab, not Command-Tab: the system's own chord cannot be taken away from it here,
            // and a second panel on every press is worse than an unfamiliar chord.
            Key.switcherChord: SwitchChord.optionTab.rawValue,
            // The list: it is the one with room for a title and the application beside it, so a
            // window can be told from its sibling without reading the title after every press.
            Key.switcherStyle: SwitchStyle.list.rawValue,
            // The order the panel has always used, and one entry per window — the point of the bar.
            Key.switcherOrder: SwitchOrder.asTheyCome.rawValue,
            Key.switcherEntries: SwitchEntry.window.rawValue
]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Keys left behind by the Dock-strip borrowing that was removed. Nothing reads them any
        // more, and a stale `reserveSpace = 1` misleads whoever inspects the domain next.
        for stale in ["reserveSpace", "dockSettingsSaved", "dockSavedAutohide", "dockSavedTilesize",
                      // The pager's two layout settings, from when it was a panel of its own in the
                      // corner rather than a row of desktops in the bar.
                      "pagerRows", "pagerCellWidth"]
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

        // A chord saved by the version that had three of them, as a name. Migrated before the
        // defaults are registered: afterwards the registered default would answer for it and the
        // name would be lost.
        if defaults.object(forKey: Key.windowMoveModifiers) == nil,
           let name = defaults.string(forKey: Key.windowMoveChord),
           let chord = MoveChord.named(name) {
            defaults.set(Int(chord.flags.rawValue), forKey: Key.windowMoveModifiers)
        }
        defaults.removeObject(forKey: Key.windowMoveChord)

        defaults.register(defaults: Self.registered)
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
        windowMove = defaults.object(forKey: Key.windowMove) as? Bool ?? false
        windowMoveModifiers = defaults.object(forKey: Key.windowMoveModifiers) as? Int
            ?? Int(MoveChord.optionShift.flags.rawValue)
        windowMoveReach = MoveReach(rawValue: defaults.string(forKey: Key.windowMoveReach) ?? "") ?? .content
        windowMoveFocus = defaults.object(forKey: Key.windowMoveFocus) as? Bool ?? true
        windowResize = defaults.object(forKey: Key.windowResize) as? Bool ?? true
        pager = defaults.object(forKey: Key.pager) as? Bool ?? false
        pagerInstant = defaults.object(forKey: Key.pagerInstant) as? Bool ?? false
        launcher = defaults.object(forKey: Key.launcher) as? Bool ?? false
        launchers = Launcher.decode(defaults.string(forKey: Key.launchers) ?? "")
        barModules = defaults.stringArray(forKey: Key.barModules) ?? ["pager"]
        hiddenModules = defaults.stringArray(forKey: Key.hiddenModules) ?? []
        desktopOrder = (defaults.array(forKey: Key.desktopOrder) as? [Int] ?? []).map(UInt64.init)
        appVolume = defaults.object(forKey: Key.appVolume) as? Bool ?? false
        showVolumeItem = defaults.object(forKey: Key.showVolumeItem) as? Bool ?? false
        showVolumeItem = defaults.object(forKey: Key.showVolumeItem) as? Bool ?? false
        appVolumeLevels = (defaults.dictionary(forKey: Key.appVolumeLevels) as? [String: Double]) ?? [:]
        switcher = defaults.object(forKey: Key.switcher) as? Bool ?? false
        switcherChord = SwitchChord(rawValue: defaults.string(forKey: Key.switcherChord) ?? "") ?? .optionTab
        switcherStyle = SwitchStyle(rawValue: defaults.string(forKey: Key.switcherStyle) ?? "") ?? .list
        switcherOrder = SwitchOrder(rawValue: defaults.string(forKey: Key.switcherOrder) ?? "") ?? .asTheyCome
        switcherEntries = SwitchEntry(rawValue: defaults.string(forKey: Key.switcherEntries) ?? "") ?? .window
        let storedPins = defaults.stringArray(forKey: Key.pinnedApps) ?? []
        pinnedApps = storedPins
        pinColour = defaults.string(forKey: Key.pinColour) ?? PinColour.fallback
        // Before the order became the user's, the bar drew the pins first and everything else in
        // first-sight order. A bar that has never been dragged keeps that arrangement: the pins go
        // where they already were, and from the first drag on, `barOrder` is the whole answer.
        barOrder = defaults.stringArray(forKey: Key.barOrder) ?? storedPins
        groupByApp = defaults.object(forKey: Key.groupByApp) as? Bool ?? true
        let radius = defaults.object(forKey: Key.cornerRadius) as? Double
        cornerRadius = radius ?? 5
        let spacing = defaults.object(forKey: Key.buttonSpacing) as? Double
        buttonSpacing = spacing ?? 4
        barColour = defaults.string(forKey: Key.barColour) ?? ""
        accentColour = defaults.string(forKey: Key.accentColour) ?? ""
        showCup = defaults.object(forKey: Key.showCup) as? Bool ?? true
        showGear = defaults.object(forKey: Key.showGear) as? Bool ?? true
        clickToMinimize = defaults.object(forKey: Key.clickToMinimize) as? Bool ?? true
        showTray = defaults.object(forKey: Key.showTray) as? Bool ?? true
        trayIncludesFinder = defaults.object(forKey: Key.trayIncludesFinder) as? Bool ?? false
        trayCollapsed = defaults.object(forKey: Key.trayCollapsed) as? Bool ?? false
        quitWhenLastWindowCloses = defaults.object(forKey: Key.quitWhenLastWindowCloses) as? Bool ?? false
        showThumbnails = defaults.object(forKey: Key.showThumbnails) as? Bool ?? false
        thumbnailDelay = defaults.object(forKey: Key.thumbnailDelay) as? Double ?? 0.6
        stayOverFullScreen = defaults.object(forKey: Key.stayOverFullScreen) as? Bool ?? false
        let title = defaults.object(forKey: Key.titleSize) as? Double
        titleSize = title ?? 11
        let minimum = defaults.object(forKey: Key.minButtonWidth) as? Double
        minButtonWidth = minimum ?? 28
        highContrast = defaults.object(forKey: Key.highContrast) as? Bool ?? false
        largeControls = defaults.object(forKey: Key.largeControls) as? Bool ?? false
        followSystemAccessibility = defaults.object(forKey: Key.followSystemAccessibility) as? Bool ?? true
        currentSpaceOnly = defaults.object(forKey: Key.currentSpaceOnly) as? Bool ?? false
        allDisplays = defaults.object(forKey: Key.allDisplays) as? Bool ?? false
        perDisplayRows = defaults.object(forKey: Key.perDisplayRows) as? Bool ?? true
    }

    /// Re-read every setting after an imported file.
    ///
    /// This repeats the reads in `init` on purpose: a method cannot touch `self` until every stored
    /// property exists, so the alternative was to give all thirty a placeholder value at declaration
    /// and let the import run through them — which writes every key back to the domain on launch and
    /// turns "absent, so use the default" into "explicitly set". Keep the two blocks in step when a
    /// setting is added; nothing else notices if they drift.
    func reload() {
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
        windowMove = defaults.object(forKey: Key.windowMove) as? Bool ?? false
        windowMoveModifiers = defaults.object(forKey: Key.windowMoveModifiers) as? Int
            ?? Int(MoveChord.optionShift.flags.rawValue)
        windowMoveReach = MoveReach(rawValue: defaults.string(forKey: Key.windowMoveReach) ?? "") ?? .content
        windowMoveFocus = defaults.object(forKey: Key.windowMoveFocus) as? Bool ?? true
        windowResize = defaults.object(forKey: Key.windowResize) as? Bool ?? true
        pager = defaults.object(forKey: Key.pager) as? Bool ?? false
        pagerInstant = defaults.object(forKey: Key.pagerInstant) as? Bool ?? false
        launcher = defaults.object(forKey: Key.launcher) as? Bool ?? false
        launchers = Launcher.decode(defaults.string(forKey: Key.launchers) ?? "")
        barModules = defaults.stringArray(forKey: Key.barModules) ?? ["pager"]
        hiddenModules = defaults.stringArray(forKey: Key.hiddenModules) ?? []
        desktopOrder = (defaults.array(forKey: Key.desktopOrder) as? [Int] ?? []).map(UInt64.init)
        appVolume = defaults.object(forKey: Key.appVolume) as? Bool ?? false
        showVolumeItem = defaults.object(forKey: Key.showVolumeItem) as? Bool ?? false
        showVolumeItem = defaults.object(forKey: Key.showVolumeItem) as? Bool ?? false
        appVolumeLevels = (defaults.dictionary(forKey: Key.appVolumeLevels) as? [String: Double]) ?? [:]
        switcher = defaults.object(forKey: Key.switcher) as? Bool ?? false
        switcherChord = SwitchChord(rawValue: defaults.string(forKey: Key.switcherChord) ?? "") ?? .optionTab
        switcherStyle = SwitchStyle(rawValue: defaults.string(forKey: Key.switcherStyle) ?? "") ?? .list
        switcherOrder = SwitchOrder(rawValue: defaults.string(forKey: Key.switcherOrder) ?? "") ?? .asTheyCome
        switcherEntries = SwitchEntry(rawValue: defaults.string(forKey: Key.switcherEntries) ?? "") ?? .window
        pinnedApps = defaults.stringArray(forKey: Key.pinnedApps) ?? []
        pinColour = defaults.string(forKey: Key.pinColour) ?? PinColour.fallback
        barOrder = defaults.stringArray(forKey: Key.barOrder) ?? pinnedApps
        groupByApp = defaults.object(forKey: Key.groupByApp) as? Bool ?? true
        cornerRadius = defaults.object(forKey: Key.cornerRadius) as? Double ?? 5
        buttonSpacing = defaults.object(forKey: Key.buttonSpacing) as? Double ?? 4
        barColour = defaults.string(forKey: Key.barColour) ?? ""
        accentColour = defaults.string(forKey: Key.accentColour) ?? ""
        showCup = defaults.object(forKey: Key.showCup) as? Bool ?? true
        showGear = defaults.object(forKey: Key.showGear) as? Bool ?? true
        clickToMinimize = defaults.object(forKey: Key.clickToMinimize) as? Bool ?? true
        showTray = defaults.object(forKey: Key.showTray) as? Bool ?? true
        trayIncludesFinder = defaults.object(forKey: Key.trayIncludesFinder) as? Bool ?? false
        trayCollapsed = defaults.object(forKey: Key.trayCollapsed) as? Bool ?? false
        quitWhenLastWindowCloses = defaults.object(forKey: Key.quitWhenLastWindowCloses) as? Bool ?? false
        showThumbnails = defaults.object(forKey: Key.showThumbnails) as? Bool ?? false
        thumbnailDelay = defaults.object(forKey: Key.thumbnailDelay) as? Double ?? 0.6
        stayOverFullScreen = defaults.object(forKey: Key.stayOverFullScreen) as? Bool ?? false
        titleSize = defaults.object(forKey: Key.titleSize) as? Double ?? 11
        minButtonWidth = defaults.object(forKey: Key.minButtonWidth) as? Double ?? 28
        highContrast = defaults.object(forKey: Key.highContrast) as? Bool ?? false
        largeControls = defaults.object(forKey: Key.largeControls) as? Bool ?? false
        followSystemAccessibility = defaults.object(forKey: Key.followSystemAccessibility) as? Bool ?? true
        currentSpaceOnly = defaults.object(forKey: Key.currentSpaceOnly) as? Bool ?? false
        allDisplays = defaults.object(forKey: Key.allDisplays) as? Bool ?? false
        perDisplayRows = defaults.object(forKey: Key.perDisplayRows) as? Bool ?? true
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

    /// Move a window by dragging it with the chord held — Alt-drag, as Windows and Linux have it.
    @Published var windowMove: Bool {
        didSet { defaults.set(windowMove, forKey: Key.windowMove) }
    }

    /// The modifiers a drag has to hold, as `CGEventFlags` bits of the four that can appear in a
    /// chord. A number rather than a name because the useful chord is the one the applications the
    /// user runs leave alone, and that is not one of three.
    @Published var windowMoveModifiers: Int {
        didSet { defaults.set(windowMoveModifiers, forKey: Key.windowMoveModifiers) }
    }

    /// The same thing as a chord: the type refuses an empty set, so nothing that reads this has to.
    var windowMoveChord: MoveChord {
        get { MoveChord(flags: CGEventFlags(rawValue: UInt64(windowMoveModifiers))) }
        set { windowMoveModifiers = Int(newValue.flags.rawValue) }
    }

    /// Whether the switcher's chord opens the bar's own window panel.
    @Published var switcher: Bool {
        didSet { defaults.set(switcher, forKey: Key.switcher) }
    }

    /// Which chord that is. Option-Tab by default: Command-Tab is macOS's own and cannot be taken from
    /// it on this system, so both panels would appear.
    @Published var switcherChord: SwitchChord {
        didSet { defaults.set(switcherChord.rawValue, forKey: Key.switcherChord) }
    }

    /// How the switcher's panel is drawn. A drawing, not a behaviour: the keys, the list of windows and
    /// everything the panel does are the same whichever one is picked.
    @Published var switcherStyle: SwitchStyle {
        didSet { defaults.set(switcherStyle.rawValue, forKey: Key.switcherStyle) }
    }

    /// The order the panel lists its entries in: as they come, or most recently used first.
    @Published var switcherOrder: SwitchOrder {
        didSet { defaults.set(switcherOrder.rawValue, forKey: Key.switcherOrder) }
    }

    /// What one entry stands for: a window, or an application with its front window.
    @Published var switcherEntries: SwitchEntry {
        didSet { defaults.set(switcherEntries.rawValue, forKey: Key.switcherEntries) }
    }

    /// How much of a window the chord grabs.
    @Published var windowMoveReach: MoveReach {
        didSet { defaults.set(windowMoveReach.rawValue, forKey: Key.windowMoveReach) }
    }

    /// Whether a grabbed window is also brought to the front. On by default; off moves it about
    /// where it lies, which is what someone lining two windows up wants.
    @Published var windowMoveFocus: Bool {
        didSet { defaults.set(windowMoveFocus, forKey: Key.windowMoveFocus) }
    }

    /// Resize a window by right-dragging it with the module's chord held. Part of the window module,
    /// and on with it: without the chord a right-button press is left to the application entirely.
    @Published var windowResize: Bool {
        didSet { defaults.set(windowResize, forKey: Key.windowResize) }
    }

    /// The pager: a small map of the desktops in the bottom right corner.
    @Published var pager: Bool {
        didSet { defaults.set(pager, forKey: Key.pager) }
    }

    /// Whether a click on a desktop switches instantly, at the cost the window server charges for it:
    /// the desktop being left stays drawn behind this one until something else switches spaces. Off,
    /// the switch is the system's own shortcut — about half a second of slide, nothing left behind.
    @Published var pagerInstant: Bool {
        didSet { defaults.set(pagerInstant, forKey: Key.pagerInstant) }
    }

    /// The launcher: one chord per application that opens a window of it, and a row of the same
    /// buttons in the bar.
    @Published var launcher: Bool {
        didSet { defaults.set(launcher, forKey: Key.launcher) }
    }

    /// The shortcuts, in the order their chords are numbered: the first opens with Control-Option-1 and
    /// the ninth with Control-Option-9, so the chord is a place in this list rather than a setting of
    /// its own. Normalised on the way to the store and on the way back — a preference edited by hand
    /// cannot outgrow its chords.
    @Published var launchers: [LauncherEntry] {
        didSet { defaults.set(Launcher.encode(launchers), forKey: Key.launchers) }
    }

    /// The desktop cells of the pager, by Space id, in the order they are drawn. Pinned: a desktop keeps
    /// the place it was first given, whatever the window server answers later.
    @Published var desktopOrder: [UInt64] {
        didSet { defaults.set(desktopOrder.map(Int.init), forKey: Key.desktopOrder) }
    }

    /// The bar's own modules, in the order they are drawn at its left end. The pager is the first one;
    /// a module added later joins the end of this list rather than needing a preference edited.
    @Published var barModules: [String] {
        didSet { defaults.set(barModules, forKey: Key.barModules) }
    }

    /// The bar's own modules that are not drawn in it. Hiding is not switching off: the module keeps
    /// working — a hidden launcher still opens windows on its chords, a hidden pager still keeps its
    /// places — and the order above is not touched, so showing one again puts it back where it was.
    @Published var hiddenModules: [String] {
        didSet { defaults.set(hiddenModules, forKey: Key.hiddenModules) }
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

    /// How round a task button's corners are, and how far apart the buttons sit.
    @Published var cornerRadius: Double {
        didSet { defaults.set(cornerRadius, forKey: Key.cornerRadius) }
    }

    @Published var buttonSpacing: Double {
        didSet { defaults.set(buttonSpacing, forKey: Key.buttonSpacing) }
    }

    /// The bar's own colour and the colour of a focused button, as `#RRGGBB`; empty means the
    /// system's — the window background and the accent colour.
    @Published var barColour: String {
        didSet { defaults.set(barColour, forKey: Key.barColour) }
    }

    @Published var accentColour: String {
        didSet { defaults.set(accentColour, forKey: Key.accentColour) }
    }

    /// Whether the cup that keeps the Mac awake, and the gear that opens this window, are on the bar
    /// at all. The bar's own right-click menu holds Settings and Quit either way.
    @Published var showCup: Bool {
        didSet { defaults.set(showCup, forKey: Key.showCup) }
    }

    @Published var showGear: Bool {
        didSet { defaults.set(showGear, forKey: Key.showGear) }
    }

    /// Whether clicking the button of the window you are already looking at minimizes it.
    @Published var clickToMinimize: Bool {
        didSet { defaults.set(clickToMinimize, forKey: Key.clickToMinimize) }
    }

    /// Whether running applications with no window are shown at the right end of the bar, and whether
    /// Finder is one of them.
    @Published var showTray: Bool {
        didSet { defaults.set(showTray, forKey: Key.showTray) }
    }

    @Published var trayIncludesFinder: Bool {
        didSet { defaults.set(trayIncludesFinder, forKey: Key.trayIncludesFinder) }
    }

    /// Whether the tray is one ▴ button that opens a list instead of an icon per application.
    @Published var trayCollapsed: Bool {
        didSet { defaults.set(trayCollapsed, forKey: Key.trayCollapsed) }
    }

    /// Whether closing an application's last window quits the application.
    @Published var quitWhenLastWindowCloses: Bool {
        didSet { defaults.set(quitWhenLastWindowCloses, forKey: Key.quitWhenLastWindowCloses) }
    }

    /// Whether the bar stays on screen over a full-screen Space — a film, a browser video gone
    /// full screen — instead of stepping aside for it.
    @Published var stayOverFullScreen: Bool {
        didSet { defaults.set(stayOverFullScreen, forKey: Key.stayOverFullScreen) }
    }

    /// Whether resting the pointer on a button shows a preview of its window, and after how long.
    @Published var showThumbnails: Bool {
        didSet { defaults.set(showThumbnails, forKey: Key.showThumbnails) }
    }

    @Published var thumbnailDelay: Double {
        didSet { defaults.set(thumbnailDelay, forKey: Key.thumbnailDelay) }
    }

    /// How large window titles are drawn, and how wide an icon-only button is allowed to get.
    @Published var titleSize: Double {
        didSet { defaults.set(titleSize, forKey: Key.titleSize) }
    }

    @Published var minButtonWidth: Double {
        didSet { defaults.set(minButtonWidth, forKey: Key.minButtonWidth) }
    }

    /// Stronger fills and a border, for anyone who finds the default shading too quiet.
    @Published var highContrast: Bool {
        didSet { defaults.set(highContrast, forKey: Key.highContrast) }
    }

    /// Bigger cup and gear, for a pointer that lands less precisely.
    @Published var largeControls: Bool {
        didSet { defaults.set(largeControls, forKey: Key.largeControls) }
    }

    /// Follow the system's Reduce Motion, Increase Contrast and Reduce Transparency switches.
    @Published var followSystemAccessibility: Bool {
        didSet { defaults.set(followSystemAccessibility, forKey: Key.followSystemAccessibility) }
    }

    /// Whether the bar shows only the windows on the Space the user is looking at.
    @Published var currentSpaceOnly: Bool {
        didSet { defaults.set(currentSpaceOnly, forKey: Key.currentSpaceOnly) }
    }

    /// Whether every display gets a bar of its own, or only the display the bar was launched on.
    @Published var allDisplays: Bool {
        didSet { defaults.set(allDisplays, forKey: Key.allDisplays) }
    }

    /// Whether each bar shows the windows of its own display, or every window on every bar.
    @Published var perDisplayRows: Bool {
        didSet { defaults.set(perDisplayRows, forKey: Key.perDisplayRows) }
    }

    /// Put every setting back the way it shipped.
    ///
    /// Pinned applications and the arrangement of the bar are the user's own content rather than
    /// settings, so they are kept — as are the window frames `ZoomTap` remembers, which are not a
    /// setting at all.
    ///
    /// The values come from `registered`, which is the one list of what a default is: the keys are
    /// deleted, and `reload()` reads every one of them back as the registered default. Setting each
    /// property to its own literal here, as this used to, was a second list that could disagree with
    /// the first — and did so silently, because nothing read it. What `reload()` then does is write
    /// each value through its `didSet`, so the domain ends up holding all of them at their defaults,
    /// exactly as a reset always did; the difference is where the numbers came from.
    func restoreDefaults() {
        for key in Self.registered.keys where key != Key.pinnedApps && key != Key.barOrder {
            defaults.removeObject(forKey: key)
        }
        reload()
    }

    /// Per-application volume: the module's switch, and the level each application is played at,
    /// kept by bundle identifier so it outlives the application.
    @Published var appVolume: Bool {
        didSet { defaults.set(appVolume, forKey: Key.appVolume) }
    }

    @Published var appVolumeLevels: [String: Double] {
        didSet { defaults.set(appVolumeLevels, forKey: Key.appVolumeLevels) }
    }

    /// The mixer in the menu bar: a speaker in the menu bar that opens the same levels.
    @Published var showVolumeItem: Bool {
        didSet { defaults.set(showVolumeItem, forKey: Key.showVolumeItem) }
    }

    /// Also hold off display sleep while the wake state is on (`caffeinate -d` as well as `-i`).
    /// On by default — without it the screen turns off on the system's own timer.
    @Published var keepDisplayAwake: Bool {
        didSet { defaults.set(keepDisplayAwake, forKey: Key.keepDisplayAwake) }
    }
}
