import AppKit
import SwiftUI

/// One button's place in the bar, as the view laid it out.
struct PillPlace {
    /// The entry the button belongs to: what a drag carries.
    let key: String
    /// The button's frame, in the bar's own coordinates (top-left origin, like SwiftUI's).
    let frame: CGRect
    /// What a press and release on this button means. The view owns it, the drag decides when it
    /// happens: SwiftUI cancels its own tap gesture as soon as a drag event arrives, so a click with
    /// two points of wobble in it did nothing at all.
    let click: () -> Void
}

/// The buttons' places, reported by the view through a preference.
struct PillPlaces: Equatable {
    var places: [String: PillPlace] = [:]

    /// The closures are not comparable; the layout is what has to match.
    static func == (left: PillPlaces, right: PillPlaces) -> Bool {
        guard left.places.count == right.places.count else { return false }
        return left.places.allSatisfy { slot, place in
            guard let other = right.places[slot] else { return false }
            return other.key == place.key && other.frame == place.frame
        }
    }
}

struct PillPlacesKey: PreferenceKey {
    static let defaultValue = PillPlaces()

    static func reduce(value: inout PillPlaces, nextValue: () -> PillPlaces) {
        value.places.merge(nextValue().places) { _, new in new }
    }
}

/// Dragging a button along the bar, driven by the mouse events the panel already receives.
///
/// The system drag session (`onDrag` + `NSItemProvider`) is what made a drop feel slow: after the
/// mouse came up, AppKit animated its drag image back to where the drag had started — but the button
/// had already moved there itself, so a ghost hung in the air for the better part of a second. There
/// is no drag session here: the button's own snapshot is an `NSImageView` moved by hand, it disappears
/// the moment the mouse comes up, and the order changes under it as the pointer crosses each button's
/// middle.
final class DragControl: ObservableObject {
    /// The entry being dragged. Published, because the bar dims it and nothing else re-renders.
    @Published private(set) var key: String?

    /// Where the buttons are, in bar coordinates. Written by the view on layout; read on mouse-down.
    var places: [String: PillPlace] = [:] {
        didSet {
            // The drop's own input, flattened once per layout rather than once per mouse event. That
            // `map` is the part that could be hoisted, and it is about a tenth of what an event
            // costs: `BarOrder.drop` still groups an entry's buttons into a dictionary and sorts them
            // by x on every call, which is where the other nine tenths are. Changing that means
            // changing the rule the drag-landing tests pin, so it was left alone.
            slots = places.values.map { (key: $0.key, frame: $0.frame) }
            // New frames mean the same x can belong to a different slot.
            lastX = nil
        }
    }

    private var slots: [(key: String, frame: CGRect)] = []
    /// The last pointer position the drop was asked about.
    private var lastX: CGFloat?

    private weak var model: BarModel?
    private weak var panel: NSWindow?
    private weak var hosting: NSView?

    /// The button the pointer went down on, before it is known whether this is a click or a drag.
    private var candidate: (key: String, start: CGPoint, frame: CGRect, click: () -> Void)?
    /// Whether a drag that started as a press actually moved anything.
    private var reordered = false
    /// The button the pointer is over, set by its own hover, and when that was.
    ///
    /// SwiftUI knows which view the pointer is on as of the last mouse move; reported frames are the
    /// layout's own answer. They agree for any press a person makes — the pointer has just moved onto
    /// the button — but they can disagree when the buttons are still sliding to their new places after
    /// a previous drop, which is exactly when a second drag starts. A hover older than a moment is not
    /// trusted: a pointer moved by a script never posts a move event, so its hover is stale.
    private var hoveredSlot: String?
    private var hoveredAt = Date.distantPast
    private var floating: NSImageView?
    /// The figure's left edge before the drag moved it, so the button stays under the part of the
    /// pointer that picked it up.
    private var grabbedOriginX: CGFloat = 0
    private var monitor: Any?

    /// How far the pointer must travel before a press becomes a drag. Below this it is a click, and
    /// the button's own tap gesture keeps it.
    private let threshold: CGFloat = 3

    /// Drop whatever is in the air. The bar hides, steps aside and resizes while a drag can be in
    /// progress, and a figure left behind would hang over the bar and eat the clicks under it.
    func cancel() {
        if key != nil || floating != nil { endDrag() }
        candidate = nil
        hoveredSlot = nil
    }

    /// Called by a button when the pointer enters or leaves it. Keyed on the button, not on the entry
    /// it belongs to: an application with three windows has three buttons, and a click has to reach
    /// the one that was clicked.
    func hover(_ slot: String, inside: Bool) {
        if inside {
            hoveredSlot = slot
            hoveredAt = Date()
        } else if hoveredSlot == slot {
            hoveredSlot = nil
        }
    }

    func start(panel: NSWindow, hosting: NSView, model: BarModel) {
        self.panel = panel
        self.hosting = hosting
        self.model = model
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            self?.handle(event) ?? event
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    // MARK: events

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let panel else { return event }
        // A drag must end even if the button came up over another window of ours — the settings
        // window, or off the edge of the screen — or the bar is left with a figure stuck to it.
        let live = candidate != nil || key != nil
        guard event.window === panel || (event.type == .leftMouseUp && live) else { return event }
        let point = self.point(of: event)

        switch event.type {
        case .leftMouseDown:
            // A stale drag (the bar hidden mid-gesture) must not survive a new press.
            if key != nil { endDrag() }
            lastTarget = nil
            lastX = nil
            candidate = pressedPlace(at: point).map {
                (key: $0.key, start: point, frame: $0.frame, click: $0.click)
            }
            reordered = false
        case .leftMouseDragged:
            guard let candidate else { return event }
            if key == nil {
                guard abs(point.x - candidate.start.x) >= threshold else { return event }
                begin(candidate)
            }
            move(to: point.x)
        case .leftMouseUp:
            // Taken before `endDrag`, which lets go of the press: a wobble that never moved a button
            // has to arrive at the click below with the button it started on.
            let pressed = candidate
            if key != nil { endDrag() }
            // A press that never moved anything is a click, even if the pointer wobbled past the
            // drag threshold on the way: a wobbling click used to do nothing at all.
            if !reordered, let pressed, pressed.frame.contains(point) {
                pressed.click()
            }
            candidate = nil
            hoveredSlot = nil
        default:
            break
        }
        return event
    }

    /// Window coordinates are bottom-left, the view's are top-left.
    private func point(of event: NSEvent) -> CGPoint {
        let location = event.locationInWindow
        return CGPoint(x: location.x, y: (panel?.frame.height ?? 0) - location.y)
    }

    // MARK: the drag itself

    private func begin(_ candidate: (key: String, start: CGPoint, frame: CGRect, click: () -> Void)) {
        key = candidate.key
        // The frame the press landed on, which is the one `pressedPlace` proved holds the point.
        floating = makeFigure(for: candidate.frame)
    }

    /// Which button a press at `point` landed on: the one the pointer is over when SwiftUI has said
    /// so recently, otherwise the one whose frame holds the point.
    private func pressedPlace(at point: CGPoint) -> PillPlace? {
        if let hoveredSlot,
           Date().timeIntervalSince(hoveredAt) < 0.5,
           let place = places[hoveredSlot],
           place.frame.contains(point) {
            return place
        }
        return places.first { $0.value.frame.contains(point) }?.value
    }

    /// Where the drag last dropped, so a mouse-move inside the same slot does not re-order the bar.
    /// A drag delivers up to 120 events a second and each one ran the whole drop calculation plus a
    /// `barOrder` copy, a `Set` and two array copies in `BarModel.move` to learn it had not moved.
    private var lastTarget: BarOrder.Target?

    private func move(to x: CGFloat) {
        // The slots are flattened once per layout, not once per event, and an event that repeats the
        // last x cannot produce a different drop or a different figure position.
        guard let start = candidate?.start, x != lastX else { return }
        lastX = x
        floating?.frame.origin.x = grabbedOriginX + (x - start.x)
        guard let key, let model else { return }
        let target = BarOrder.drop(forX: x, places: slots, dragging: key)
        guard target != lastTarget else { return }
        lastTarget = target
        switch target {
        case .before(let before):
            reordered = model.move(key, before: before) || reordered
        case .last:
            reordered = model.move(key, before: nil) || reordered
        case .nowhere:
            break
        }
    }

    private func makeFigure(for frame: CGRect) -> NSImageView? {
        guard let hosting, let panel, let container = panel.contentView else { return nil }
        let height = panel.frame.height
        // SwiftUI measures from the top of the bar, AppKit from the bottom.
        let rect = NSRect(x: frame.minX,
                          y: height - frame.maxY,
                          width: frame.width,
                          height: frame.height).integral
        guard rect.width > 1, rect.height > 1,
              let rep = hosting.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        hosting.cacheDisplay(in: rect, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)

        let view = NSImageView(image: image)
        view.imageScaling = .scaleAxesIndependently
        view.frame = rect
        view.wantsLayer = true
        view.layer?.shadowColor = NSColor.black.cgColor
        view.layer?.shadowOpacity = 0.45
        view.layer?.shadowRadius = 5
        view.layer?.shadowOffset = CGSize(width: 0, height: -2)
        container.addSubview(view)
        grabbedOriginX = rect.origin.x
        return view
    }

    private func endDrag() {
        floating?.removeFromSuperview()
        floating = nil
        key = nil
        candidate = nil
    }

}
