import AppKit
import SwiftUI

/// What opens the panel, and — the part that matters — whether macOS can be kept out of the way.
enum SwitchChord: String, CaseIterable, Identifiable {
    /// Option-Tab. Nothing else on the system claims it, so the panel does not have to *suppress*
    /// anything: our tap takes the key, and if it ever failed to, Option-Tab would simply do nothing
    /// in the application instead of opening a second panel. This is the default for that reason.
    case optionTab
    /// Command-Tab, the system's own. Measured on macOS 27: the Dock's switcher opens before any event
    /// tap sees the key — even a HID tap that swallows it — so both panels appear. Offered because
    /// macOS may change, and because a machine where it works should be allowed to use it.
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

    /// Only the system's own chord has to be taken at the HID level, and only it is worth the price:
    /// a HID tap cannot be exercised by a synthetic key at all, so nothing about it can be measured
    /// here. Option-Tab is read at the session level, where the probes can reach it.
    var needsHID: Bool { self == .commandTab }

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
}

/// What the panel draws. Owned by `Switcher`, touched on the main thread only.
final class SwitchModel: ObservableObject {
    @Published var windows: [TaskWindow] = []
    @Published var index = 0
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
    /// Hides the panel if no key arrives, so a lost key-up cannot leave it on screen forever.
    private var idle: DispatchWorkItem?

    private static let rowHeight: CGFloat = 44
    private static let width: CGFloat = 460
    private static let maxRows = 9
    private static let tab: Int64 = 48
    private static let escape: Int64 = 53

    func configure(enabled: Bool, chord: SwitchChord) {
        state.lock()
        let hadChord = self.chord
        self.enabled = enabled
        self.chord = chord
        state.unlock()
        guard !enabled || chord != hadChord else { return }
        DispatchQueue.main.async { self.hide(commit: false) }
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
            list = SwitchList(windows)
        }
        list?.step(step)
        model.windows = list?.windows ?? []
        model.index = list?.index ?? 0
        show()
    }

    /// This desktop's windows on the screen the pointer is on: the same answer the bar gives each of
    /// its rows, which is the point — the panel and the bar cannot disagree about where a window is.
    private func windowsOnPointerScreen() -> [TaskWindow] {
        let screens = NSScreen.screens
        let pointer = NSEvent.mouseLocation
        let here = screens.first { $0.frame.contains(pointer) }
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let display = (here?.deviceDescription[key] as? NSNumber)?.uint32Value
        // Only what is on this desktop. A window the window server draws on another Space cannot be
        // switched to from here — focusing it leaves the front application where it was, so the panel
        // would offer a row that does nothing. The bar applies the same filter when "only this desktop"
        // is on, which is what makes the two agree.
        let mine = Spaces.onActiveSpace(TaskWindow.list()).filter { window in
            guard let display,
                  let owner = Bars.display(of: window.frame, screens: screens) else { return true }
            return owner == display
        }
        // The window in front anchors the list, so the first press has somewhere to go; the rest keep
        // the order the bar has. `TaskWindow.list()` is per application, not a z-order, so without
        // this the anchor would be whatever application launched first.
        return mine.filter { $0.isFrontmost } + mine.filter { !$0.isFrontmost }
    }

    private func show() {
        let rows = min(model.windows.count, Self.maxRows)
        let height = CGFloat(rows) * Self.rowHeight + 12
        let panel = panel ?? makePanel()
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main else { return }
        let frame = NSRect(x: (screen.frame.midX - Self.width / 2).rounded(),
                           y: (screen.frame.midY - height / 2).rounded(),
                           width: Self.width, height: height)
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
        chosen.focus()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.rowHeight),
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

/// The panel's contents: one row per window, the selected one in the accent colour.
private struct SwitcherView: View {
    @ObservedObject var model: SwitchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.windows.prefix(9).enumerated()), id: \.element.id) { position, window in
                HStack(spacing: 10) {
                    if let icon = window.icon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 20, height: 20)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(window.title.isEmpty ? window.appName : window.title)
                            .font(.system(size: 12))
                            .lineLimit(1)
                        Text(window.appName)
                            .font(.system(size: 10))
                            .foregroundStyle(position == model.index ? Color.white.opacity(0.8) : .secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(height: 44)
                .background(position == model.index ? Color.accentColor : Color.clear)
                .foregroundStyle(position == model.index ? Color.white : Color.primary)
            }
        }
        .padding(6)
        .frame(width: 460)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}
