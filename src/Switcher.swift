import AppKit
import SwiftUI

/// What opens the panel, and — the part that matters — whether macOS can be kept out of the way.
enum SwitchChord: String, CaseIterable, Identifiable {
    /// Option-Tab. Nothing else on the system claims it, so the panel does not have to *suppress*
    /// anything: our tap takes the key, and if it ever failed to, Option-Tab would simply do nothing
    /// in the application instead of opening a second panel. This is the default for that reason.
    case optionTab
    /// Command-Tab, the system's own. A tap cannot take it — measured, the Dock's switcher opens before
    /// any tap sees the key — so choosing this switches the system's own binding off while the module is
    /// on (symbolic hotkey 1, `SystemHotKey`) and gives it back when the module is off or the bar quits.
    case commandTab

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optionTab: return "Option + Tab"
        case .commandTab: return "Command + Tab"
        }
    }

    var modifier: CGEventFlags {
        switch self {
        case .optionTab: return .maskAlternate
        case .commandTab: return .maskCommand
        }
    }

    /// Whether choosing this chord means switching off a binding macOS owns. It is also the only case
    /// where the app changes anything outside its own preferences, which is why it is the reason every
    /// exit path puts the hotkey back.
    var takesSystemShortcut: Bool { self == .commandTab }

    /// Exactly this modifier, not the other one: ⌘⌥⇥ is not the trigger.
    func tests(_ flags: CGEventFlags) -> Bool {
        flags.intersection([.maskCommand, .maskAlternate]) == modifier
    }
}

/// Which way the selection moves when the chord is pressed again.
enum SwitchStep {
    case forward
    case backward
}

/// The rows a switcher walks through, and where it is in them.
///
/// Plain data, apart from the panel, for the same reason `Zoom` is apart from `ZoomTap`: wrapping and
/// where the first press lands are the parts that can be wrong in a way nothing shows until the list is
/// long, and they can be tested without windows.
struct SwitchList {
    let windows: [TaskWindow]
    private(set) var index = 0

    init(_ windows: [TaskWindow]) {
        self.windows = windows
    }

    var selected: TaskWindow? {
        windows.indices.contains(index) ? windows[index] : nil
    }

    /// Move by one, wrapping at both ends. The list starts on the window in front, which is where the
    /// user already is, so the *first* press of a session is what takes them somewhere else.
    mutating func step(_ step: SwitchStep) {
        guard !windows.isEmpty else { return }
        switch step {
        case .forward: index = (index + 1) % windows.count
        case .backward: index = (index - 1 + windows.count) % windows.count
        }
    }

    /// The first row the panel draws.
    ///
    /// Whole pages rather than a sliding window: stepping past the last visible tile turns the page
    /// instead of shuffling every tile one place, and the selected row is always one of the ones on
    /// screen. With the list that is nine rows at a time; with the grid, whole rows of icons.
    func start(showing shown: Int) -> Int {
        guard shown > 0 else { return 0 }
        return (index / shown) * shown
    }
}

/// What the panel draws. Owned by `Switcher`, touched on the main thread only.
final class SwitchModel: ObservableObject {
    /// The entries of this press: one per window, or one per application.
    @Published var windows: [TaskWindow] = []
    @Published var index = 0
    /// Which drawing the panel uses, the layout it came out as, and the first window of the page in
    /// `windows`. All three are set together, by one press.
    @Published var style = SwitchStyle.list
    @Published var entry = SwitchEntry.window
    @Published var layout = SwitchStyle.list.layout(items: 0, limit: .zero)
    @Published var start = 0
    /// How many windows each entry stands for, when the panel lists applications rather than windows.
    @Published var counts: [UInt: Int] = [:]
    /// The pictures the preview layout has captured so far, by window id. Empty until one arrives, and
    /// empty for good without Screen Recording.
    @Published var pictures: [UInt: CGImage] = [:]

    /// The window the panel is pointing at, for the footer an icon-only layout draws.
    var selected: TaskWindow? {
        windows.indices.contains(index) ? windows[index] : nil
    }

    func count(of window: TaskWindow) -> Int {
        counts[window.id] ?? 1
    }
}

/// ⌘⇥ into a panel of this screen's windows.
///
/// The system's ⌘⇥ belongs to Dock.app and lists applications, so the only way to get a per-window list
/// is to take the keys before the Dock sees them — which the session tap already can. The panel is
/// non-activating and takes no keys of its own: `MouseTap` reads them and hands them here, one method
/// for the tap thread (`handle`) and everything else on the main thread.
///
/// The swallow is bounded by the process: a bar that is not running sees no ⌘⇥ to take, so a crash
/// cannot leave the keyboard without an application switcher.
final class Switcher {
    /// Read on the tap thread, written from the main thread.
    private let state = NSLock()
    private var enabled = false
    private var chord: SwitchChord = .optionTab
    private var isShown = false

    // The rest is the main thread's alone.
    private let model = SwitchModel()
    private var panel: NSPanel?
    private var list: SwitchList?
    /// Which drawing the panel uses, what an entry stands for, and the order they come in. Set from
    /// settings on the main thread, like everything else here.
    private var style: SwitchStyle = .list
    private var entry: SwitchEntry = .window
    private var order: SwitchOrder = .asTheyCome
    /// Hides the panel if no key arrives, so a lost key-up cannot leave it on screen forever.
    private var idle: DispatchWorkItem?
    /// How many windows each entry of the current list stands for, when entries are applications.
    private var counts: [UInt: Int] = [:]
    /// Pictures already captured, by window id, so a second press does not pay for the same frames.
    private var pictures: [UInt: CGImage] = [:]
    /// When each picture was taken. A picture is shown while a fresh one is on its way, and taken again
    /// once it is older than `shotLifetime` — a switcher that kept the first frame of a window forever
    /// would show a page that had been scrolled three screens ago.
    private var shotAt: [UInt: Date] = [:]
    private static let shotLifetime: TimeInterval = 2
    /// The ids a capture is on its way for, so two presses do not ask twice.
    private var capturing: Set<UInt> = []
    /// The batch in flight, so switching the module off can cancel what it was going to keep. Never
    /// cancelled when the panel merely hides: a picture that arrives a moment late is one the next
    /// press does not have to wait for.
    private var shots: Task<Void, Never>?

    private static let tab: Int64 = 48
    private static let escape: Int64 = 53

    func configure(enabled: Bool, chord: SwitchChord, style: SwitchStyle, entry: SwitchEntry,
                   order: SwitchOrder) {
        self.style = style
        self.entry = entry
        self.order = order
        state.lock()
        let hadChord = self.chord
        self.enabled = enabled
        self.chord = chord
        state.unlock()
        guard !enabled || chord != hadChord else { return }
        DispatchQueue.main.async {
            self.hide(commit: false)
            guard !enabled else { return }
            // Off is not the same as hidden: the frames are megabytes and nothing is drawing them.
            self.shots?.cancel()
            self.shots = nil
            self.pictures.removeAll()
            self.shotAt.removeAll()
            self.model.pictures = [:]
        }
    }

    /// The chord as it stands, read under the lock so the tap thread and the settings agree.
    private func chordOn(_ flags: CGEventFlags) -> Bool {
        state.lock()
        let chord = self.chord
        state.unlock()
        return chord.tests(flags)
    }

    /// The modifier whose release commits the switch — the chord's own, since ⌥⇥ is let go of ⌥.
    private var chordModifier: CGEventFlags {
        state.lock()
        defer { state.unlock() }
        return chord.modifier
    }

    // MARK: the keys, on the tap thread

    /// Same convention as the mouse rules: nil takes the event away from everything else.
    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        state.lock()
        let enabled = self.enabled
        let shown = self.isShown
        state.unlock()
        guard enabled else { return pass }

        switch type {
        case .keyDown:
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            if key == Self.tab, chordOn(event.flags) {
                // Taken whether or not there is anything to show: the alternative is the system panel
                // appearing on some presses and not others, which is worse than a press that does
                // nothing on a desktop with no windows at all.
                let step: SwitchStep = event.flags.contains(.maskShift) ? .backward : .forward
                DispatchQueue.main.async { self.step(step) }
                return nil
            }
            if key == Self.escape, shown {
                DispatchQueue.main.async { self.hide(commit: false) }
                return nil
            }
            if shown {
                // Any other key means the user is done choosing, and is typing it for the window they
                // chose — so the switch is committed and the key goes on to it.
                DispatchQueue.main.async { self.hide(commit: true) }
            }
            return pass

        case .keyUp:
            // The Dock's switcher commits on Tab-up; this one commits on ⌘-up, so the up of the Tab
            // that opened it belongs to nobody.
            if event.getIntegerValueField(.keyboardEventKeycode) == Self.tab, shown { return nil }
            return pass

        case .flagsChanged:
            if shown, !event.flags.contains(chordModifier) {
                DispatchQueue.main.async { self.hide(commit: true) }
            }
            return pass

        default:
            return pass
        }
    }

    // MARK: the panel, on the main thread

    private func step(_ step: SwitchStep) {
        if list == nil {
            let windows = windowsOnPointerScreen()
            guard !windows.isEmpty else { return }
            list = SwitchList(arranged(windows))
        }
        list?.step(step)
        guard let list, let screen = pointerScreen() else { return }
        // The layout is decided once per press, from the style in settings and the screen the pointer
        // is on: it is what sizes the panel and what decides how many windows are on this page.
        let layout = style.layout(items: list.windows.count, limit: screen.frame.size)
        model.windows = list.windows
        model.index = list.index
        model.style = style
        model.entry = entry
        model.counts = counts
        model.layout = layout
        model.start = list.start(showing: layout.shown)
        model.pictures = pictures
        show(layout, on: screen)
        loadPictures(layout: layout)
    }

    /// The entries of this press: in the order the settings ask for, and folded into one per application
    /// when that is what they ask for.
    private func arranged(_ windows: [TaskWindow]) -> [TaskWindow] {
        let ordered = SwitchArrange.ordered(windows, by: order, recency: RecentApps.shared.order)
        guard entry == .app else {
            counts = [:]
            return ordered
        }
        let folded = SwitchArrange.folded(ordered)
        counts = Dictionary(folded.map { ($0.window.id, $0.count) }, uniquingKeysWith: { first, _ in first })
        return folded.map(\.window)
    }

    /// The preview layout's pictures: ask for the ones this page has none of, and publish them as they
    /// arrive. The panel is already up and drawn with application icons, so nothing waits for a capture.
    private func loadPictures(layout: SwitchLayout) {
        guard style == .previews else { return }
        let page = model.windows.dropFirst(model.start).prefix(layout.shown)
        let now = Date()
        let wanted = page.filter {
            !capturing.contains($0.id)
                && now.timeIntervalSince(shotAt[$0.id] ?? .distantPast) > Self.shotLifetime
        }
        guard !wanted.isEmpty else { return }
        let size = CGSize(width: layout.item.width - 8, height: layout.item.height - 26)
        let ids = Set(wanted.map(\.id))
        capturing.formUnion(ids)
        let request = Array(wanted)
        shots = Task { [weak self] in
            let images = await WindowShot.capture(request, fitting: size)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.capturing.subtract(ids)
                // Every id asked about is stamped, picture or not. A window that can never be captured
                // — refused, unpairable, or no Screen Recording permission — was otherwise asked for
                // again on every press, enumeration and all, for as long as the session lasted.
                let at = Date()
                for (id, image) in images { self.pictures[id] = image }
                for id in ids { self.shotAt[id] = at }
                self.trimPictures()
                self.model.pictures = self.pictures
            }
        }
    }

    /// Bound the cache. A window id is only worth what a press is likely to ask for next, so once it is
    /// past a screenful or two the entries that are not in the current list go.
    private func trimPictures() {
        guard pictures.count > 60 else { return }
        let keep = Set(model.windows.map(\.id))
        pictures = pictures.filter { keep.contains($0.key) }
        shotAt = shotAt.filter { keep.contains($0.key) }
    }

    /// The display the pointer is on, which is the one the panel opens on.
    private func pointerScreen() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
    }

    /// This desktop's windows on the screen the pointer is on: the same answer the bar gives each of
    /// its rows, which is the point — the panel and the bar cannot disagree about where a window is.
    private func windowsOnPointerScreen() -> [TaskWindow] {
        let screens = NSScreen.screens
        let display = pointerScreen().flatMap(Bars.displayID(of:))
        // Only what is on this desktop. A window the window server draws on another Space cannot be
        // switched to from here — focusing it leaves the front application where it was, so the panel
        // would offer a row that does nothing. The bar applies the same filter when "only this desktop"
        // is on, which is what makes the two agree.
        let mine = Spaces.onActiveSpace(TaskWindow.list()).filter {
            guard let display else { return true }
            return Bars.onDisplay($0.frame, display, screens: screens)
        }
        // The rest keep the order the bar has; the window in front anchors the list, which
        // `SwitchArrange.ordered` does — `TaskWindow.list()` is per application, not a z-order, so
        // without that the anchor would be whatever application launched first.
        return mine
    }

    /// Draw the panel at the size the layout asked for, in the middle of the screen it belongs to.
    private func show(_ layout: SwitchLayout, on screen: NSScreen) {
        let panel = panel ?? makePanel()
        let size = layout.panel
        let frame = NSRect(x: (screen.frame.midX - size.width / 2).rounded(),
                           y: (screen.frame.midY - size.height / 2).rounded(),
                           width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        state.lock()
        isShown = true
        state.unlock()
        idle?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide(commit: false) }
        idle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    private func hide(commit: Bool) {
        idle?.cancel()
        idle = nil
        panel?.orderOut(nil)
        state.lock()
        isShown = false
        state.unlock()
        let chosen = list?.selected
        list = nil
        model.windows = []
        model.index = 0
        guard commit, let chosen else { return }
        // The focus is not this thread's work. It is a run of Accessibility calls into another
        // application, and un-minimizing one is the slowest of them: `raise` waits for the window's
        // own animation — measured on a minimized Chromium window, 380 of the 414 ms `focus()` takes.
        // A window that has been ordered out only leaves the screen when the main thread is free to
        // get back to its event loop (measured: ordered out, then blocked 700 ms, still drawn for the
        // whole block), so focusing here kept the panel over the animation the switch had just
        // started. Our own window is the exception: AppKit orders it front, so it has to be here.
        guard chosen.pid != getpid() else { return chosen.focus() }
        DispatchQueue.global(qos: .userInitiated).async { chosen.focus() }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            // A placeholder: every press sets the frame the layout asks for before the panel is shown.
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // Above the bar and the Dock, and over a full-screen Space: a switcher under the film the user
        // is looking at would be worse than the system one.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: SwitcherView(model: model))
        self.panel = panel
        return panel
    }
}

/// The panel's contents, drawn the way Settings says: a list, a row of cards, icons, a grid of them, or
/// the windows themselves as pictures.
///
/// One view rather than five panels: the panel, its level, its Space behaviour and the keys that drive it
/// are the same whatever is inside it, and only the arrangement changes.
private struct SwitcherView: View {
    @ObservedObject var model: SwitchModel

    private typealias Tile = (position: Int, window: TaskWindow)

    /// The windows this page draws, with where each one sits in the panel rather than in the whole list.
    private var page: [Tile] {
        guard model.layout.shown > 0 else { return [] }
        return model.windows
            .dropFirst(model.start)
            .prefix(model.layout.shown)
            .enumerated()
            .map { (position: $0.offset, window: $0.element) }
    }

    /// Where the selected window sits on this page. The page is derived from the selection, so this
    /// is inside it; the fallback keeps a tile from claiming to be chosen if that ever changes.
    ///
    /// Arithmetic rather than a count of `page`, which is a computed property: every tile asked, and
    /// a full page of previews rebuilt that array — sixty structs and their strings, per tile.
    private var chosen: Int {
        let position = model.index - model.start
        let showing = min(model.layout.shown, max(0, model.windows.count - model.start))
        return (0..<showing).contains(position) ? position : -1
    }

    private var layout: SwitchLayout { model.layout }

    var body: some View {
        content
            .padding(SwitchLayout.padding)
            .frame(width: layout.panel.width, height: layout.panel.height, alignment: .topLeading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var content: some View {
        switch model.style {
        case .list: listBody
        case .cards: cardsBody
        case .icons, .grid: iconsBody
        case .previews: previewsBody
        }
    }

    /// Icon, title and application, stacked. The default, and the only one with room for an application
    /// name beside the title.
    private var listBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(page, id: \.window.id) { row in
                HStack(spacing: 10) {
                    tile(row.window, size: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name(of: row.window))
                            .font(.system(size: 12))
                            .lineLimit(1)
                        Text(detail(of: row.window))
                            .font(.system(size: 10))
                            .foregroundStyle(row.position == chosen ? Color.white.opacity(0.8) : .secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(width: layout.item.width, height: layout.item.height, alignment: .leading)
                .background(row.position == chosen ? Color.accentColor : Color.clear)
                .foregroundStyle(row.position == chosen ? Color.white : Color.primary)
            }
        }
        .frame(width: layout.item.width, height: height(of: layout.rows), alignment: .topLeading)
    }

    /// The same two lines, turned on their side: a card per window, left to right.
    private var cardsBody: some View {
        HStack(spacing: 0) {
            ForEach(page, id: \.window.id) { card in
                VStack(spacing: 3) {
                    tile(card.window, size: 40)
                    Text(name(of: card.window))
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(detail(of: card.window))
                        .font(.system(size: 9))
                        .foregroundStyle(card.position == chosen ? Color.white.opacity(0.8) : .secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 4)
                .frame(width: layout.item.width, height: layout.item.height)
                .background {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(card.position == chosen ? Color.accentColor : Color.clear)
                }
                .foregroundStyle(card.position == chosen ? Color.white : Color.primary)
            }
        }
        .frame(height: layout.item.height, alignment: .topLeading)
    }

    /// Icons alone, in one row or wrapped into rows of five. The tile carries no text, so the entry that
    /// is about to open is named underneath — without it two windows of one application are the same
    /// picture.
    private var iconsBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 0) {
                    ForEach(row, id: \.window.id) { item in
                        ZStack {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(item.position == chosen ? Color.accentColor : Color.clear)
                            tile(item.window, size: 44)
                        }
                        .frame(width: layout.item.width, height: layout.item.height)
                    }
                }
            }
            if layout.footer, let selected = model.selected {
                Text(name(of: selected))
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 6)
                    .frame(height: SwitchLayout.footerHeight)
            }
        }
        .frame(width: CGFloat(layout.columns) * layout.item.width,
               height: height(of: layout.rows) + (layout.footer ? SwitchLayout.footerHeight : 0),
               alignment: .topLeading)
    }

    /// The windows themselves, with their titles: the preview layout. A tile shows the application icon
    /// until its picture has been captured, so the panel is usable the instant it opens and gets better a
    /// moment later.
    private var previewsBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 0) {
                    ForEach(row, id: \.window.id) { item in
                        VStack(spacing: 3) {
                            ZStack {
                                Rectangle().fill(Color.black.opacity(0.28))
                                if let picture = model.pictures[item.window.id] {
                                    Image(decorative: picture, scale: 1)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                } else {
                                    tile(item.window, size: 40)
                                }
                            }
                            .frame(width: layout.item.width - 8, height: layout.item.height - 26)
                            // The application's own icon in the corner of its window, once there is a
                            // picture to sit it on: the title underneath says the same thing, but the
                            // icon is what the eye finds first, and it is how a window of an
                            // application is told from a sibling of another one at a glance.
                            .overlay(alignment: .topLeading) {
                                if model.pictures[item.window.id] != nil, let icon = item.window.icon {
                                    // A plate under it, not just a shadow: a pale application icon on a
                                    // white page — TextEdit on its own document — disappeared with the
                                    // shadow alone, measured in a capture.
                                    Image(nsImage: icon)
                                        .resizable()
                                        .frame(width: 18, height: 18)
                                        .padding(3)
                                        .background(.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 6))
                                        .padding(4)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            Text(name(of: item.window))
                                .font(.system(size: 10))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(height: 16)
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 4)
                        .frame(width: layout.item.width, height: layout.item.height)
                        .background {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(item.position == chosen ? Color.accentColor : Color.clear)
                        }
                        .foregroundStyle(item.position == chosen ? Color.white : Color.primary)
                    }
                }
            }
        }
        .frame(width: CGFloat(layout.columns) * layout.item.width, height: height(of: layout.rows),
               alignment: .topLeading)
    }

    /// The page cut into rows of as many tiles as the layout has columns.
    private var rows: [[Tile]] {
        // One read of the page: it is a computed property, and the stride asked for it once per row.
        let current = page
        let columns = max(1, layout.columns)
        return stride(from: 0, to: current.count, by: columns).map { start in
            Array(current[start..<min(start + columns, current.count)])
        }
    }

    private func height(of rows: Int) -> CGFloat {
        CGFloat(rows) * layout.item.height
    }

    /// What the entry is called. One entry per application is named after the application; a window
    /// entry after the window, falling back to its application when the window has no title.
    private func name(of window: TaskWindow) -> String {
        if model.entry == .app { return window.appName }
        return window.title.isEmpty ? window.appName : window.title
    }

    /// The second line: which application, or how many windows the entry stands for.
    private func detail(of window: TaskWindow) -> String {
        let count = model.count(of: window)
        if count > 1 { return "\(count) windows" }
        return model.entry == .app ? name(ofWindowOnly: window) : window.appName
    }

    /// A window entry's own title, for the line under an application that has only one window.
    private func name(ofWindowOnly window: TaskWindow) -> String {
        window.title.isEmpty ? window.appName : window.title
    }

    private func tile(_ window: TaskWindow, size: CGFloat) -> some View {
        Group {
            if let icon = window.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: size, height: size)
            } else {
                Color.clear
                    .frame(width: size, height: size)
            }
        }
    }
}
