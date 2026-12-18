import AppKit
import ApplicationServices
import Foundation

// Ordering is the one piece of myBar with a rule worth pinning down: the accessibility API
// reports an app's windows front-to-back, so the window you focus arrives first. Feeding that
// straight to the bar made buttons jump around. Run with scripts/test.sh.

func window(_ id: UInt, _ pid: pid_t, _ bundle: String? = nil) -> TaskWindow {
    TaskWindow(
        id: id,
        pid: pid,
        bundleID: bundle,
        title: "window \(id)",
        appName: "app \(pid)",
        icon: nil,
        isMinimized: false,
        isFrontmost: false,
        frame: CGRect(x: 0, y: 0, width: 800, height: 600),
        element: AXUIElementCreateSystemWide()
    )
}

var failures = 0

func check(_ name: String, _ got: [UInt], _ want: [UInt], line: Int = #line) {
    if got == want {
        print("  ok    \(name)")
    } else {
        failures += 1
        print("  FAIL  \(name): got \(got), want \(want) (line \(line))")
    }
}

func check(_ name: String, _ ok: Bool, line: Int = #line) {
    if ok {
        print("  ok    \(name)")
    } else {
        failures += 1
        print("  FAIL  \(name) (line \(line))")
    }
}

print("single app")
var single = StableOrder()
check("first pass keeps the order it was given",
      single.apply([window(1, 10), window(2, 10)]).map(\.id), [1, 2])
check("focusing the second window leaves the buttons alone",
      single.apply([window(2, 10), window(1, 10)]).map(\.id), [1, 2])
check("a new window is appended, not inserted where it appeared",
      single.apply([window(3, 10), window(2, 10), window(1, 10)]).map(\.id), [1, 2, 3])
check("closing a window keeps the others in place",
      single.apply([window(3, 10), window(1, 10)]).map(\.id), [1, 3])
check("reopening a window appends it to the end",
      single.apply([window(1, 10), window(3, 10), window(4, 10)]).map(\.id), [1, 3, 4])

print("several apps")
var multi = StableOrder()
_ = multi.apply([window(1, 10), window(2, 10), window(3, 20), window(4, 20)])
check("one app's windows stay grouped when another app is focused",
      multi.apply([window(4, 20), window(2, 10), window(3, 20), window(1, 10)]).map(\.id), [1, 2, 3, 4])

var late = StableOrder()
_ = late.apply([window(1, 10)])
check("a newly launched app goes after the running one",
      late.apply([window(9, 30), window(1, 10)]).map(\.id), [1, 9])

// Only the window ranks are pruned; an application's rank is kept for the session so it comes back
// where it was. Pruning the two together is the natural tidy-up, and it reads correct.
var gone = StableOrder()
_ = gone.apply([window(1, 10), window(2, 20)])
_ = gone.apply([window(2, 20)])
check("an application that comes back keeps the place it had",
      gone.apply([window(3, 10), window(2, 20)]).map(\.id), [3, 2])

// The bar stands down while anything is drawn over its strip. Only the Dock can reserve bottom
// screen space, so a window that reaches the bottom edge wins, and the rule has to treat a
// window dragged over the edge the same as a film: the bar must not sit on top of either.
print("occlusion")
let display = CGRect(x: 0, y: 0, width: 1470, height: 956)
let bar = CGRect(x: 0, y: 0, width: 1470, height: 40)                       // the bar's strip
let zoomedToStrip = CGRect(x: 0, y: 40, width: 1470, height: 883)           // Dock reserved below
let fullscreen = CGRect(x: 0, y: 0, width: 1470, height: 956)

check("a fullscreen window covers the strip",
      Occlusion.occludes(bar, windows: [fullscreen]))
check("a fullscreen Space, whose window stops at the menu bar, covers it too",
      Occlusion.occludes(bar, windows: [CGRect(x: 0, y: 0, width: 1470, height: 923)]))
check("a window zoomed to the reserved strip leaves the bar alone",
      !Occlusion.occludes(bar, windows: [zoomedToStrip]))
check("a window dragged over the bottom edge takes the bar off the screen",
      Occlusion.occludes(bar, windows: [CGRect(x: 120, y: -200, width: 600, height: 300)]))
check("a window resting exactly on the strip's top edge does not",
      !Occlusion.occludes(bar, windows: [CGRect(x: 0, y: 40, width: 400, height: 300)]))
check("a window in the middle of the display does not",
      !Occlusion.occludes(bar, windows: [CGRect(x: 100, y: 300, width: 600, height: 400)]))
check("a window on another display does not",
      !Occlusion.occludes(bar, windows: [CGRect(x: 1470, y: 0, width: 1920, height: 1080)]))
check("a hidden window is not in the list, and an empty list clears the bar",
      !Occlusion.occludes(bar, windows: []))

print("staying on top")
let slid = CGRect(x: 100, y: 0, width: 800, height: 500)                     // over the strip, below the top
check("a window slid over the bar does not take it away",
      !Occlusion.takesBarAway(bar, windows: [slid], fullscreen: false, mode: .stayOnTop))
check("the same window does take it away when stepping aside",
      Occlusion.takesBarAway(bar, windows: [slid], fullscreen: false, mode: .stepAside))
check("a window that stops at the bar leaves it alone either way",
      !Occlusion.takesBarAway(bar, windows: [zoomedToStrip], fullscreen: false, mode: .stayOnTop)
      && !Occlusion.takesBarAway(bar, windows: [zoomedToStrip], fullscreen: false, mode: .stepAside))
check("a fullscreen Space still takes the bar away",
      Occlusion.takesBarAway(bar, windows: [], fullscreen: true, mode: .stayOnTop))
check("a video fullscreen still takes it away",
      Occlusion.takesBarAway(bar, windows: [fullscreen], fullscreen: true, mode: .stayOnTop))
check("an empty display in either mode leaves the bar on screen",
      !Occlusion.takesBarAway(bar, windows: [], fullscreen: false, mode: .stayOnTop)
      && !Occlusion.takesBarAway(bar, windows: [], fullscreen: false, mode: .stepAside))

print("the top of the display")
check("a window across the menu bar's strip is what fullscreen looks like",
      Occlusion.reachesTopOfDisplay(CGRect(x: 0, y: 923, width: 1470, height: 33), display: display))
check("a window that fills the work area stops below it",
      !Occlusion.reachesTopOfDisplay(CGRect(x: 0, y: 0, width: 1470, height: 923), display: display))
check("a narrow window at the top is not fullscreen",
      !Occlusion.reachesTopOfDisplay(CGRect(x: 0, y: 923, width: 700, height: 33), display: display))
check("the system's own windows are not applications covering the bar",
      Occlusion.isSystem("Dock") && Occlusion.isSystem("Window Server")
      && Occlusion.isSystem("Notification Centre") && Occlusion.isSystem("Control Centre")
      && Occlusion.isSystem("Notification Center") && Occlusion.isSystem("Control Center")
      && Occlusion.isSystem("Screenshot") && Occlusion.isSystem("screencapture")
      && !Occlusion.isSystem("Finder") && !Occlusion.isSystem("myBar"))

print("double-click zoom")
// Cocoa coordinates: the bar sits on the bottom edge, the menu bar takes the top 33 pt.
let zoomVisible = CGRect(x: 0, y: 0, width: 1470, height: 923)
let zoomStrip = CGRect(x: 0, y: 0, width: 1470, height: 40)
let target = Zoom.maximized(visible: zoomVisible, strip: zoomStrip)
check("a zoom stops on the bar's top edge", target == CGRect(x: 0, y: 40, width: 1470, height: 883))
check("the same zoom with a reserving Dock is identical",
      Zoom.maximized(visible: CGRect(x: 0, y: 40, width: 1470, height: 883), strip: zoomStrip)
      == CGRect(x: 0, y: 40, width: 1470, height: 883))
check("a bar taller than the usable area leaves no height",
      Zoom.maximized(visible: zoomVisible, strip: CGRect(x: 0, y: 0, width: 1470, height: 1000)).height == 0)

let windowBox = CGRect(x: 100, y: 100, width: 800, height: 600)
func hit(_ role: String, _ ancestors: [String] = [], dy: CGFloat = 12) -> ZoomHit {
    ZoomHit(role: role, ancestors: ancestors, point: CGPoint(x: 500, y: 100 + dy), window: windowBox)
}
check("an AppKit title bar reports the window itself, and is taken", Zoom.claims(hit("AXWindow")))
check("a Chromium stack of groups in the top band is taken",
      Zoom.claims(hit("AXGroup", ["AXGroup", "AXGroup"])))
check("a double-click below the title band is left to the application",
      !Zoom.claims(hit("AXGroup", dy: Zoom.band + 1)))
check("a control keeps its own clicks", !Zoom.claims(hit("AXButton")))
check("a tab keeps its own clicks", !Zoom.claims(hit("AXRadioButton", ["AXTabGroup"])))
check("a control anywhere between the point and the window is enough to stand back",
      !Zoom.claims(hit("AXGroup", ["AXGroup", "AXButton"])))
check("text content is selected, not zoomed", !Zoom.claims(hit("AXTextArea", ["AXScrollArea"])))
check("a web page inside the top band is chrome, because a frameless window keeps its drag strip there",
      Zoom.claims(hit("AXGroup", ["AXGroup", "AXWebArea"])))
check("a window that draws its own title bar as content is taken",
      Zoom.claims(hit("AXScrollArea", ["AXScrollArea", "AXGroup", "AXGroup"])))
check("the window's own title text is part of the title bar",
      Zoom.claims(hit("AXStaticText", ["AXStaticText"])))
check("text inside a web page's top band is chrome too — a frameless window puts its title there",
      Zoom.claims(hit("AXStaticText", ["AXStaticText", "AXWebArea"])))
check("a link keeps its clicks even in the top band", !Zoom.claims(hit("AXLink")))
check("a click outside the window's width is never taken",
      !Zoom.claims(ZoomHit(role: "AXGroup", ancestors: [], point: CGPoint(x: 5000, y: 110), window: windowBox)))

check("Cocoa's frame is flipped for Accessibility",
      Zoom.accessibility(CGRect(x: 0, y: 40, width: 1470, height: 883), screenMaxY: 956)
      == CGRect(x: 0, y: 33, width: 1470, height: 883))

let zoomed = CGRect(x: 0, y: 40, width: 1470, height: 883)
check("a window in the zoomed frame counts as maximized", Zoom.isMaximized(zoomed, target: target))
check("a window a few points off still counts", Zoom.isMaximized(zoomed.insetBy(dx: 1, dy: 1), target: target))
check("an ordinary window is not maximized", !Zoom.isMaximized(windowBox, target: target))
check("a window snapped to a size grid still counts as maximized",
      Zoom.isMaximized(CGRect(x: 0, y: 40, width: 1472, height: 889), target: target))
check("the application's own zoom is larger than the slack allows",
      !Zoom.isMaximized(CGRect(x: 0, y: 40, width: 1470, height: 919), target: target))

let osZoom = CGRect(x: 0, y: 33, width: 1470, height: 923)
check("an ordinary window is maximized by myBar", Zoom.decide(current: windowBox, target: target, hasSaved: false) == .maximize)
check("a window myBar maximized is restored", Zoom.decide(current: zoomed, target: target, hasSaved: true) == .restore)
check("a window already in the zoomed frame without a saved frame is held, not passed on",
      Zoom.decide(current: zoomed, target: target, hasSaved: false) == .hold)
check("the application's own zoom is left to the application",
      Zoom.decide(current: osZoom, target: target, hasSaved: false) == .pass)
check("a window lower than the frame is the one worth trying to pull up",
      Zoom.isLargerThanTarget(osZoom, target: target)
      && !Zoom.isLargerThanTarget(zoomed, target: target))
check("even with a stale saved frame, a window the application zoomed is left alone",
      Zoom.decide(current: osZoom, target: target, hasSaved: true) == .pass)
check("an OS zoom that reaches the bottom edge is not this frame",
      !Zoom.isMaximized(CGRect(x: 0, y: 0, width: 1470, height: 923), target: target))

print("moving a window by dragging")
// Alt-drag: the chord decides, the reach decides, and the frame is measured from the grab.
let chordFlags: CGEventFlags = [.maskAlternate, .maskShift]
check("the default chord moves with Option and Shift held",
      MoveChord.optionShift.tests(chordFlags))
check("Option alone is not the default chord, so Terminal keeps its rectangular selection",
      !MoveChord.optionShift.tests([.maskAlternate]))
check("Shift alone is not the chord either", !MoveChord.optionShift.tests([.maskShift]))
check("the device bits the flags carry do not break the chord",
      MoveChord.optionShift.tests([.maskAlternate, .maskShift, .maskNonCoalesced]))
check("the Option preset is Option alone, and Shift on top of it is a different chord",
      MoveChord.option.tests([.maskAlternate]) && !MoveChord.option.tests(chordFlags))
check("the Command preset is Command and Shift",
      MoveChord.commandShift.tests([.maskCommand, .maskShift]))
check("either half of the Command chord alone is not the chord",
      !MoveChord.commandShift.tests([.maskCommand]) && !MoveChord.commandShift.tests([.maskShift]))
check("the presets do not answer for each other",
      !MoveChord.optionShift.tests([.maskCommand, .maskShift])
      && !MoveChord.commandShift.tests(chordFlags))

// A chord the user builds from four switches: any set works, the empty one does not.
check("Control and Option can be the chord, and Option alone then is not",
      MoveChord(flags: [.maskControl, .maskAlternate]).tests([.maskControl, .maskAlternate])
      && !MoveChord(flags: [.maskControl, .maskAlternate]).tests([.maskAlternate]))
check("a chord with no modifiers falls back to the default instead of taking every drag",
      MoveChord(flags: []).flags == MoveChord.optionShift.flags && !MoveChord(flags: []).isEmpty)
check("bits that are not modifiers do not become part of a chord",
      MoveChord(flags: [.maskNonCoalesced]).flags == MoveChord.optionShift.flags)
check("the title writes the modifiers in the order macOS does",
      MoveChord(flags: [.maskCommand, .maskShift, .maskControl, .maskAlternate]).title == "⌃⌥⇧⌘"
      && MoveChord.optionShift.title == "⌥⇧")
check("a chord saved by name by the version with three of them still reads",
      MoveChord.named("commandShift") == .commandShift && MoveChord.named("option") == .option
      && MoveChord.named("nonsense") == nil)

let middle = ZoomHit(role: "AXGroup", ancestors: [], point: CGPoint(x: 500, y: 400), window: windowBox)
func takes(_ hit: ZoomHit, _ chord: MoveChord = .optionShift, _ reach: MoveReach = .content,
           pid: pid_t = 900, clickState: Int64 = 1) -> Bool {
    WindowMove.claims(clickState: clickState, flags: chordFlags, chord: chord, reach: reach,
                      hit: hit, pid: pid, own: 4242)
}
check("anywhere in the window is grabbed when the reach is the whole window", takes(middle))
check("the title bar only refuses the middle of the window", !takes(middle, .optionShift, .titleBar))
check("the title bar only takes the band the double-click rule already knows", takes(hit("AXGroup", dy: 12), .optionShift, .titleBar))
check("a click without the chord belongs to the application",
      !WindowMove.claims(clickState: 1, flags: [.maskShift], chord: .optionShift, reach: .content,
                         hit: middle, pid: 900, own: 4242))
check("the second click of a pair never starts a drag, on a title bar or anywhere else",
      !takes(middle, clickState: 2) && !takes(hit("AXGroup", dy: 12), clickState: 2))
check("the bar never grabs its own windows", !takes(middle, pid: 4242))
check("a window that has no pid is not grabbed", !takes(middle, pid: 0))
check("a hit with no window behind it is not grabbed",
      !takes(ZoomHit(role: "AXGroup", ancestors: [], point: CGPoint(x: 500, y: 400), window: .zero)))

let grabbedBox = CGRect(x: 100, y: 100, width: 800, height: 600)
check("the window follows the pointer by the distance it has travelled",
      WindowMove.moved(grabbedBox, from: CGPoint(x: 500, y: 300), to: CGPoint(x: 600, y: 350))
      == CGRect(x: 200, y: 150, width: 800, height: 600))
check("a drag to the left and up moves the window back",
      WindowMove.moved(grabbedBox, from: CGPoint(x: 500, y: 300), to: CGPoint(x: 380, y: 240))
      == CGRect(x: -20, y: 40, width: 800, height: 600))
check("a drag onto a display above the main one keeps its negative coordinates",
      WindowMove.moved(grabbedBox, from: CGPoint(x: 500, y: 300), to: CGPoint(x: -300, y: -120))
      == CGRect(x: -700, y: -320, width: 800, height: 600))
check("a drag never changes the size",
      WindowMove.moved(grabbedBox, from: CGPoint(x: 500, y: 300), to: CGPoint(x: 4000, y: 3000)).size
      == grabbedBox.size)
check("the position is measured from the grab, so a half point the pointer moved is not rounded away",
      WindowMove.moved(grabbedBox, from: CGPoint(x: 500, y: 300), to: CGPoint(x: 500.5, y: 300.5)).minX
      == 100.5)
check("one big move is the same place as two small ones from the same grab",
      WindowMove.moved(grabbedBox, from: CGPoint(x: 500, y: 300), to: CGPoint(x: 520, y: 300))
      .minX == WindowMove.moved(grabbedBox, from: CGPoint(x: 500, y: 300), to: CGPoint(x: 510, y: 300)).minX + 10)

// A chord-held double-click anywhere on a window is the double-click rule's — the same frame, the same
// memory of what to put back — except on a title bar, where ZoomTap has already taken the click.
func zoomsDoubleClick(_ hit: ZoomHit, clickState: Int64 = 2, chord: MoveChord = .optionShift,
                      reach: MoveReach = .content, zoomEnabled: Bool = true,
                      flags: CGEventFlags = chordFlags, pid: pid_t = 900) -> Bool {
    WindowMove.zoomsOnDoubleClick(clickState: clickState, flags: flags, chord: chord, reach: reach,
                                  zoomEnabled: zoomEnabled, hit: hit, pid: pid, own: 4242)
}
check("a chord double-click in the content belongs to the zoom rule", zoomsDoubleClick(middle))
check("only the second click of the pair zooms, the first is a grab", !zoomsDoubleClick(middle, clickState: 1))
check("a title bar stays the double-click tap's, so the click is not taken twice",
      !zoomsDoubleClick(hit("AXGroup", dy: 12)))
check("with the double-click rule switched off the chord does not zoom",
      !zoomsDoubleClick(middle, zoomEnabled: false))
check("title bar only keeps the chord off the content, double-click included",
      !zoomsDoubleClick(middle, reach: .titleBar))
check("the chord is still required for the zoom",
      !zoomsDoubleClick(middle, flags: [.maskAlternate]))
check("the bar does not zoom its own windows", !zoomsDoubleClick(middle, pid: 4242))
check("a hit with no window behind it is not zoomed",
      !zoomsDoubleClick(ZoomHit(role: "AXGroup", ancestors: [], point: CGPoint(x: 500, y: 400), window: .zero)))

// Right-drag resizing: where the press landed decides which edges move, and the frame follows the
// pointer from the grab. The same `windowBox` as above: 100…900 across, 100…700 down.
print("resizing by right-drag")
// windowBox is 100…900 across and 100…700 down, so its middle is 500,400 and its middle circle has a
// radius of 75 pt (an eighth of the 600 pt shorter side).
func zone(_ point: CGPoint, in frame: CGRect = windowBox) -> ResizeZone {
    Resize.zone(at: point, in: frame)
}
check("the middle circle is an eighth of the shorter side",
      Resize.circle(in: windowBox) == 75)
check("a small window still gets a circle worth aiming at",
      Resize.circle(in: CGRect(x: 0, y: 0, width: 60, height: 60)) == Resize.smallestCircle)
check("a big window does not get a plate in the middle",
      Resize.circle(in: CGRect(x: 0, y: 0, width: 4000, height: 1200)) == Resize.largestCircle)
check("a press in the bottom-right quadrant grabs the bottom and the right",
      zone(CGPoint(x: 890, y: 690)) == ResizeZone(horizontal: .end, vertical: .end))
check("a press in the top-left quadrant grabs the other two",
      zone(CGPoint(x: 110, y: 110)) == ResizeZone(horizontal: .start, vertical: .start))
check("a press in the top-right quadrant grabs the right and the top",
      zone(CGPoint(x: 890, y: 110)) == ResizeZone(horizontal: .end, vertical: .start))
check("a press in the bottom-left quadrant grabs the left and the bottom",
      zone(CGPoint(x: 110, y: 690)) == ResizeZone(horizontal: .start, vertical: .end))
check("the middle of a side is that side's two corners now, not a band of its own",
      zone(CGPoint(x: 890, y: 400)) == ResizeZone(horizontal: .end, vertical: .end))
check("the very middle of the window resizes around the centre",
      zone(CGPoint(x: 500, y: 400)) == ResizeZone(horizontal: .both, vertical: .both))
check("a press inside the circle is still the middle",
      zone(CGPoint(x: 560, y: 400)) == ResizeZone(horizontal: .both, vertical: .both))
check("a press a few points outside the circle is the corner it points at",
      zone(CGPoint(x: 580, y: 400)) == ResizeZone(horizontal: .end, vertical: .end))
check("the circle is round: 56 pt out on both axes is 79 pt away, so it is the corner",
      zone(CGPoint(x: 556, y: 456)) == ResizeZone(horizontal: .end, vertical: .end))
check("and just inside that diagonal is the middle",
      zone(CGPoint(x: 550, y: 450)) == ResizeZone(horizontal: .both, vertical: .both))
check("a window with no size has no zones", zone(CGPoint(x: 0, y: 0), in: .zero) == .none)
check("a 60 pt window keeps a circle of 32, so its corners are still reachable",
      zone(CGPoint(x: 4, y: 4), in: CGRect(x: 0, y: 0, width: 60, height: 60))
      == ResizeZone(horizontal: .start, vertical: .start)
      && zone(CGPoint(x: 30, y: 30), in: CGRect(x: 0, y: 0, width: 60, height: 60))
      == ResizeZone(horizontal: .both, vertical: .both))

func resized(from grab: CGPoint, to point: CGPoint, in frame: CGRect = windowBox) -> CGRect {
    Resize.frame(frame, from: grab, to: point, zone: Resize.zone(at: grab, in: frame))
}
let corner = CGPoint(x: 890, y: 690)
check("dragging a corner out grows the window by the distance the pointer travelled",
      resized(from: corner, to: CGPoint(x: 990, y: 790)) == CGRect(x: 100, y: 100, width: 900, height: 700))
check("dragging it back in shrinks the window instead",
      resized(from: corner, to: CGPoint(x: 790, y: 590)) == CGRect(x: 100, y: 100, width: 700, height: 500))
check("the corner being dragged keeps its opposite corner exactly where it was",
      resized(from: corner, to: CGPoint(x: 990, y: 790)).minX == windowBox.minX
      && resized(from: corner, to: CGPoint(x: 990, y: 790)).minY == windowBox.minY)
let farCorner = CGPoint(x: 110, y: 110)
check("the opposite corner moves its own origin and keeps the far corner still",
      resized(from: farCorner, to: CGPoint(x: 60, y: 60)) == CGRect(x: 50, y: 50, width: 850, height: 650)
      && resized(from: farCorner, to: CGPoint(x: 60, y: 60)).maxX == windowBox.maxX
      && resized(from: farCorner, to: CGPoint(x: 60, y: 60)).maxY == windowBox.maxY)
check("a press on the middle of a side now moves that side's corner in both directions",
      resized(from: CGPoint(x: 890, y: 400), to: CGPoint(x: 940, y: 460))
      == CGRect(x: 100, y: 100, width: 850, height: 660))
check("the middle grows around the centre: both edges move, and the centre stays",
      resized(from: CGPoint(x: 500, y: 400), to: CGPoint(x: 520, y: 420))
      == CGRect(x: 80, y: 80, width: 840, height: 640))
check("the same from the middle inwards",
      resized(from: CGPoint(x: 500, y: 400), to: CGPoint(x: 480, y: 380))
      == CGRect(x: 120, y: 120, width: 760, height: 560))
check("a window never takes a size below the floor, and the edges it was not dragged from stay put",
      resized(from: corner, to: CGPoint(x: 0, y: 690))
      == CGRect(x: 100, y: 100, width: Resize.minimum.width, height: 600))
check("the same from the far corner, which moves the origin to keep the opposite one still",
      resized(from: farCorner, to: CGPoint(x: 2000, y: 2000))
      == CGRect(x: 860, y: 660, width: 40, height: 40))
check("a half point the pointer moved is not rounded away",
      resized(from: corner, to: CGPoint(x: 890.5, y: 690.5)).size == CGSize(width: 800.5, height: 600.5))
check("how many events the drag took does not change the frame: each is measured from the grab",
      resized(from: corner, to: CGPoint(x: 910, y: 690)) == CGRect(x: 100, y: 100, width: 820, height: 600))
check("nothing is written for a pointer that has not moved",
      resized(from: corner, to: corner) == windowBox)

// Who a right-drag belongs to: the same chord the mover uses, held.
func grabs(_ hit: ZoomHit, pid: pid_t = 900, own: pid_t = 4242,
           flags: CGEventFlags = chordFlags) -> Bool {
    Resize.claims(flags: flags, chord: .optionShift, hit: hit, pid: pid, own: own)
}
check("a press on an application's window is the resizer's", grabs(middle))
check("a right-button press without the chord is the application's",
      !grabs(middle, flags: []))
check("the chord is the mover's, so a different chord does not resize",
      !grabs(middle, flags: [.maskControl, .maskAlternate]))
check("the device bits the flags carry do not break the chord",
      grabs(middle, flags: [.maskAlternate, .maskShift, .maskNonCoalesced]))
check("the bar never resizes its own windows", !grabs(middle, pid: 4242))
check("a window that has no pid is not resized", !grabs(middle, pid: 0))
check("a hit with no window behind it is not resized",
      !grabs(ZoomHit(role: "AXGroup", ancestors: [], point: CGPoint(x: 500, y: 400), window: .zero)))
check("a press reported outside the window it found is not a resize of it",
      !grabs(ZoomHit(role: "AXGroup", ancestors: [], point: CGPoint(x: 5000, y: 400), window: windowBox)))

// How often a drag is allowed to write. A write is the application's work, so the pace follows what
// the last one cost; a window that takes a write per event is written every event.
check("a write that costs nothing waits for nothing",
      Resize.pause(after: 0) == 0)
check("a fast window is written on every event: half a millisecond waits a millisecond",
      Resize.pause(after: 0.0005) == 0.001)
check("the measured 2.1 ms of a Chromium resize waits 4.2 ms, which is inside an 8 ms pointer event",
      abs(Resize.pause(after: 0.0021) - 0.0042) < 0.00001)
check("a slow window buys itself twice its cost, which is what stops the queue growing",
      Resize.pause(after: 0.012) == 0.024)
check("and never more than 40 ms between writes, so a window that is very slow still follows",
      Resize.pause(after: 0.9) == Resize.longestPause)

// The pager: a row of desktop cells that fits in the bar, the little windows inside them, and which
// cell a point is over. Also the order the bar draws its own modules in.
print("the pager")
let desktopSize = CGSize(width: 1470, height: 956)
check("a cell is as tall as the bar allows and as wide as the screen's shape",
      Pager.cellSize(barHeight: 32, display: desktopSize) == CGSize(width: 34, height: 22))
check("a bar too short to draw in still gets a cell with a floor",
      Pager.cellSize(barHeight: 8, display: desktopSize).height == 14)
check("two desktops are two cells with the gap between them",
      Pager.cells(count: 2, cell: CGSize(width: 34, height: 22))
      == [CGRect(x: 0, y: 0, width: 34, height: 22), CGRect(x: 37, y: 0, width: 34, height: 22)])
check("the strip is as wide as its cells and their gaps",
      Pager.width(count: 2, cell: CGSize(width: 34, height: 22)) == 71
      && Pager.width(count: 1, cell: CGSize(width: 34, height: 22)) == 34
      && Pager.width(count: 0, cell: CGSize(width: 34, height: 22)) == 0)
let strip = Pager.cells(count: 2, cell: CGSize(width: 34, height: 22))
check("a point over a cell names it, and the gap between cells names nothing",
      Pager.cell(at: CGPoint(x: 10, y: 10), cells: strip) == 0
      && Pager.cell(at: CGPoint(x: 40, y: 10), cells: strip) == 1
      && Pager.cell(at: CGPoint(x: 35, y: 10), cells: strip) == nil
      && Pager.cell(at: CGPoint(x: 200, y: 10), cells: strip) == nil)
check("a desktop keeps the place it was first given",
      Pager.ordered([387, 1], remembered: [1, 387]) == [1, 387])
check("a desktop seen for the first time goes on the end",
      Pager.ordered([1, 387, 42], remembered: [1, 387]) == [1, 387, 42])
check("a desktop that is gone closes its gap and the rest keep their order",
      Pager.ordered([387, 42], remembered: [1, 387]) == [387, 42])
check("nothing remembered yet is the window server's order",
      Pager.ordered([387, 1], remembered: []) == [387, 1])
check("a repeat in the remembered list is not drawn twice",
      Pager.ordered([1], remembered: [1, 1]) == [1])
let grouped = Pager.byDesktop([
    PagerWindow(id: 1, space: 1, frame: .zero),
    PagerWindow(id: 2, space: 1, frame: .zero),
    PagerWindow(id: 3, space: 387, frame: .zero),
    PagerWindow(id: 4, space: 999, frame: .zero)
], desktops: [1, 387])
check("windows are grouped by the desktop they are on, and a desktop the pager does not draw is left out",
      grouped[1]?.map(\.id) == [1, 2] && grouped[387]?.map(\.id) == [3] && grouped[999] == nil)

// The bar's own modules, in the order the settings file names them.
check("the order stored is the order drawn",
      BarModule.ordered(["launcher", "pager"]) == [.launcher, .pager])
check("a module the list does not name joins the end rather than vanishing",
      BarModule.ordered([]) == BarModule.allCases)
check("an id nothing knows any more is dropped",
      BarModule.ordered(["nonsense"]) == BarModule.allCases)
check("a repeat is kept once",
      BarModule.ordered(["pager", "pager"]) == [.pager, .launcher])
check("and every case has a name and a symbol",
      BarModule.allCases.allSatisfy { !$0.title.isEmpty && !$0.symbol.isEmpty })
check("nothing hidden draws the whole list, in order",
      BarModule.visible([.pager, .launcher], hidden: []) == [.pager, .launcher])
check("a hidden module is not drawn and the rest keep their places",
      BarModule.visible([.pager, .launcher], hidden: ["launcher"]) == [.pager]
      && BarModule.visible([.launcher, .pager], hidden: ["launcher"]) == [.pager])
check("an id nothing knows any more is ignored",
      BarModule.visible([.pager, .launcher], hidden: ["nonsense"]) == [.pager, .launcher])
check("hiding everything draws nothing at all",
      BarModule.visible([.pager, .launcher], hidden: ["pager", "launcher"]) == [])

print("the command-tab switcher")
var switcherList = SwitchList([window(1, 10), window(2, 10), window(3, 10)])
check("a new list starts on the window in front", switcherList.selected?.id == 1)
switcherList.step(.forward)
check("the first press goes to the next window, not to the one already in front",
      switcherList.selected?.id == 2)
switcherList.step(.forward)
check("and on to the next", switcherList.selected?.id == 3)
switcherList.step(.forward)
check("forward wraps to the first", switcherList.selected?.id == 1)
switcherList.step(.backward)
check("backward wraps to the last", switcherList.selected?.id == 3)
var backwards = SwitchList([window(1, 10), window(2, 10), window(3, 10)])
backwards.step(.backward)
check("shift from the front goes to the last window", backwards.selected?.id == 3)
var alone = SwitchList([window(7, 10)])
alone.step(.forward)
check("one window stays selected however often it is stepped", alone.selected?.id == 7)
var nothing = SwitchList([])
nothing.step(.forward)
check("an empty desktop has no selection and stepping it does nothing", nothing.selected == nil)

print("the switcher's chord")
check("Option + Tab fires on Option alone", SwitchChord.optionTab.tests([.maskAlternate]))
check("Option + Tab is not fired by Command and Option together",
      !SwitchChord.optionTab.tests([.maskAlternate, .maskCommand]))
check("Command + Tab fires on Command alone", SwitchChord.commandTab.tests([.maskCommand]))
check("Command + Tab is not fired by Option", !SwitchChord.commandTab.tests([.maskAlternate]))
check("a bare Tab is nobody's chord",
      !SwitchChord.optionTab.tests([]) && !SwitchChord.commandTab.tests([]))
check("letting go of the chord's own modifier is what commits the switch",
      SwitchChord.optionTab.modifier == .maskAlternate && SwitchChord.commandTab.modifier == .maskCommand)
check("only the system's own chord costs a system binding",
      SwitchChord.commandTab.takesSystemShortcut && !SwitchChord.optionTab.takesSystemShortcut)
// The names are what a saved choice is read back through, so they are pinned literally: a case
// renamed would otherwise fall back to the default and silently reset the setting.
check("the chord names in the defaults still read",
      SwitchChord.allCases.map(\.rawValue) == ["optionTab", "commandTab"])

print("the switcher's layouts")

func size(_ width: CGFloat, _ height: CGFloat) -> CGSize {
    CGSize(width: width, height: height)
}
/// What this Mac's screen is, rounded: panels are sized from the display they open on.
let wide = size(1470, 956)

let listed = SwitchStyle.list.layout(items: 3, limit: wide)
check("the list is one column of three rows",
      listed.columns == 1 && listed.rows == 3 && listed.shown == 3)
check("each row 44 pt tall inside a 460 pt panel",
      listed.item == size(448, 44) && listed.panel == size(460, 144))
check("and it stops at twelve rows",
      SwitchStyle.list.layout(items: 20, limit: wide).shown == 12)

let cards = SwitchStyle.cards.layout(items: 3, limit: wide)
check("cards run left to right", cards.columns == 3 && cards.rows == 1 && cards.shown == 3)
check("in a panel as wide as its cards",
      cards.panel == size(3 * 104 + 12, 104))
check("as many as the screen has room for",
      SwitchStyle.cards.layout(items: 20, limit: wide).shown == 13)

let icons = SwitchStyle.icons.layout(items: 3, limit: wide)
check("icons are one row, titled underneath", icons.rows == 1 && icons.footer)
check("in 72 pt tiles, with a line for the title",
      icons.item == size(72, 72) && icons.panel == size(3 * 72 + 12, 72 + 12 + 22))
check("and the strip stops at ten",
      SwitchStyle.icons.layout(items: 14, limit: wide).shown == 10)

let grid = SwitchStyle.grid.layout(items: 7, limit: wide)
check("the grid wraps at five", grid.columns == 5 && grid.rows == 2 && grid.shown == 7)
check("a narrow screen gets fewer columns",
      SwitchStyle.grid.layout(items: 6, limit: size(200, 400)).columns == 2)
check("and gives up rows the screen cannot hold",
      SwitchStyle.grid.layout(items: 70, limit: wide).shown == 60)
check("nothing to show is no tiles",
      SwitchStyle.allCases.allSatisfy { $0.layout(items: 0, limit: wide).shown == 0 })
check("the layout names in the defaults still read",
      SwitchStyle.allCases.map(\.rawValue) == ["list", "cards", "icons", "grid", "previews"])
check("and says what it is",
      SwitchStyle.allCases.allSatisfy { !$0.title.isEmpty && !$0.summary.isEmpty })

var paged = SwitchList((0..<20).map { window(UInt($0 + 1), 10) })
check("a page starts at the first row", paged.start(showing: 9) == 0)
for _ in 0..<9 { paged.step(.forward) }
check("the tenth row turns it, so the selection is never off the panel",
      paged.index == 9 && paged.start(showing: 9) == 9)
for _ in 0..<9 { paged.step(.forward) }
check("and the twentieth is on the last page",
      paged.index == 18 && paged.start(showing: 9) == 18)
check("with no rows there is no page",
      paged.start(showing: 0) == 0 && SwitchList([]).start(showing: 9) == 0)

print("pairing a window with the window server's")

// Accessibility and ScreenCaptureKit share no identity, which is why a picture used to be paired on
// frame and title — and why two maximized windows of one application got each other's pictures. The
// number Accessibility can be asked for answers it exactly; anything that is not a window answers
// nothing rather than a wrong number.
check("a non-window has no window number",
      AX.windowNumber(of: AXUIElementCreateSystemWide()) == nil)
check("and neither does an element made out of an application",
      AX.windowNumber(of: AXUIElementCreateApplication(getpid())) == nil)
// The two checks above pass whether the symbol is there or not, which is the whole failure mode: on a
// macOS that stops exporting it every picture silently falls back to the frame-and-title guess.
check("the private window-number symbol is still there to ask", AX.pairsExactly)

// The recorder the "most recent" order rests on. Every order check hands `ordered` a literal list,
// so the arithmetic that builds it had never been exercised.
let recents = RecentApps()
recents.note("com.b")
recents.note("com.a")
check("a recently used application goes to the front", recents.order == ["com.a", "com.b"])
recents.note("com.b")
check("activating one again moves it, it does not appear twice", recents.order == ["com.b", "com.a"])
for i in 0..<30 { recents.note("com.b\(i)") }
check("and the list is bounded", recents.order.count == 24)

print("the switcher's order and what an entry is")

func entry(_ id: UInt, app: String, pid: pid_t, front: Bool = false) -> TaskWindow {
    TaskWindow(id: id, pid: pid, bundleID: app, title: "w\(id)", appName: app, icon: nil,
               isMinimized: false, isFrontmost: front,
               frame: CGRect(x: 0, y: 0, width: 800, height: 600),
               element: AXUIElementCreateSystemWide())
}

let trio = [entry(1, app: "com.a", pid: 10), entry(2, app: "com.b", pid: 20),
            entry(3, app: "com.a", pid: 10)]
check("as they come puts the window in front first",
      SwitchArrange.ordered([entry(1, app: "com.a", pid: 10),
                             entry(2, app: "com.a", pid: 10, front: true),
                             entry(3, app: "com.b", pid: 20)],
                            by: .asTheyCome, recency: []).map(\.id) == [2, 1, 3])
check("most recent follows the applications' own order",
      SwitchArrange.ordered(trio, by: .recent, recency: ["com.b", "com.a"]).map(\.id) == [2, 1, 3])
check("an application never used comes after every one that was",
      SwitchArrange.ordered(trio, by: .recent, recency: ["com.a"]).map(\.id) == [1, 3, 2])
check("two windows of one application keep the order they are stacked in",
      SwitchArrange.ordered(trio + [entry(4, app: "com.b", pid: 20)],
                            by: .recent, recency: ["com.b", "com.a"]).map(\.id) == [2, 4, 1, 3])
check("the window in front leads its own application, whatever order macOS lists them in",
      SwitchArrange.ordered([entry(1, app: "com.a", pid: 10),
                             entry(2, app: "com.a", pid: 10, front: true)],
                            by: .recent, recency: ["com.a"]).map(\.id) == [2, 1])
check("with no history the order is the one it was given",
      SwitchArrange.ordered(trio, by: .recent, recency: []).map(\.id) == [1, 2, 3])
check("a window whose application has no bundle id is not lost",
      SwitchArrange.ordered([entry(1, app: "", pid: 30), entry(2, app: "com.b", pid: 20)],
                            by: .recent, recency: ["com.a"]).map(\.id) == [1, 2])

let folded = SwitchArrange.folded(trio)
check("one entry per application keeps the first window it saw",
      folded.map(\.window.id) == [1, 2])
check("and says how many windows it stands for", folded.map(\.count) == [2, 1])
check("an application with one window is still one entry",
      SwitchArrange.folded([entry(1, app: "com.a", pid: 10)]).map(\.count) == [1])
check("folding nothing is nothing", SwitchArrange.folded([]).isEmpty)
check("the order and entry names in the defaults still read",
      SwitchOrder.allCases.map(\.rawValue) == ["asTheyCome", "recent"]
          && SwitchEntry.allCases.map(\.rawValue) == ["window", "app"])
check("and says what it is",
      SwitchOrder.allCases.allSatisfy { !$0.title.isEmpty && !$0.summary.isEmpty }
          && SwitchEntry.allCases.allSatisfy { !$0.title.isEmpty && !$0.summary.isEmpty })

let previews = SwitchStyle.previews.layout(items: 4, limit: wide)
check("a preview is a picture with its title, so no footer",
      previews.item == size(176, 124) && !previews.footer)
check("four of them make a row", previews.columns == 4 && previews.rows == 1 && previews.shown == 4)
check("in a panel as wide as the four",
      previews.panel == size(4 * 176 + 12, 124 + 12))
check("more than five wrap", SwitchStyle.previews.layout(items: 7, limit: wide).rows == 2)
check("a narrow screen takes fewer of them",
      SwitchStyle.previews.layout(items: 3, limit: size(300, 400)).columns == 1)
check("and previews of nothing are no tiles",
      SwitchStyle.previews.layout(items: 0, limit: wide).shown == 0)

print("pins and the order of the bar")
let textEdit = "com.example.textedit"
let finder = "com.example.finder"
let terminal = "com.example.terminal"

check("with no order yet, entries arrive in the order the bar kept",
      BarOrder.layout(windows: [window(1, 10, textEdit), window(2, 20, finder)],
                      order: [], pinned: [], unit: .application).map(\.key) == [textEdit, finder])
check("a dragged order decides where the buttons are",
      BarOrder.layout(windows: [window(1, 10, textEdit), window(2, 20, finder)],
                      order: [finder, textEdit], pinned: [], unit: .application).map(\.key) == [finder, textEdit])
check("an app's windows stay together under its one entry",
      BarOrder.layout(windows: [window(1, 20, finder), window(2, 10, textEdit), window(3, 20, finder)],
                      order: [finder, textEdit], pinned: [],
                      unit: .application).first.map { $0.windows.map(\.id) } == [1, 3])

let withPin = BarOrder.layout(windows: [window(1, 10, textEdit), window(2, 20, finder)],
                              order: [textEdit, terminal, finder], pinned: [terminal], unit: .application)
check("a pin with no windows holds its place in the middle of the bar",
      withPin.map(\.key) == [textEdit, terminal, finder])
check("that entry is the application on its own",
      withPin.count == 3 && withPin[1].windows.isEmpty && withPin[1].isPinned)
check("pinning an app does not move it: the order is the only thing that says where a button is",
      BarOrder.layout(windows: [window(2, 20, finder), window(1, 10, textEdit)],
                      order: [finder, textEdit], pinned: [textEdit], unit: .application).map(\.key) == [finder, textEdit])

check("an entry that quit is not drawn, and keeps its place for when it returns",
      BarOrder.layout(windows: [window(1, 10, textEdit)], order: [finder, textEdit], pinned: [], unit: .application)
      .map(\.key) == [textEdit])
check("...and it returns to that place",
      BarOrder.layout(windows: [window(1, 10, textEdit), window(2, 20, finder)],
                      order: [finder, textEdit], pinned: [], unit: .application).map(\.key) == [finder, textEdit])
check("a pin the order has never seen goes last, not first",
      BarOrder.layout(windows: [window(1, 10, textEdit)], order: [textEdit], pinned: [terminal], unit: .application)
      .map(\.key) == [textEdit, terminal])
check("a window with no bundle identifier still gets an entry of its own",
      BarOrder.layout(windows: [window(1, 10)], order: [], pinned: [], unit: .application).map(\.key) == ["pid:10"])

let three = ["a", "b", "c"]
check("dragging a button forward gives it the place it was dropped on",
      BarOrder.moved(three, moving: "a", before: "c") == ["b", "a", "c"])
check("dragging a button backward gives it the place it was dropped on",
      BarOrder.moved(three, moving: "c", before: "a") == ["c", "a", "b"])
check("a button dropped onto its own neighbour stays where it is",
      BarOrder.moved(three, moving: "a", before: "b") == three)
check("the last button dropped on the neighbour in front of it stays too",
      BarOrder.moved(three, moving: "b", before: "c") == three)
check("a button dropped onto itself changes nothing",
      BarOrder.moved(three, moving: "b", before: "b") == three)
check("a button that has gone since the drag started changes nothing",
      BarOrder.moved(three, moving: "z", before: "b") == three)
check("dropping on the empty part of the bar puts the button last",
      BarOrder.movedToEnd(three, moving: "a") == ["b", "c", "a"])
check("a button already last is not written to the defaults again",
      BarOrder.movedToEnd(three, moving: "c") == three)

print("grouping windows")
let twoFinder = [window(1, 10, finder), window(2, 10, finder)]
check("with grouping on, two windows of one application are one place",
      BarOrder.layout(windows: twoFinder, order: [], pinned: [], unit: .application).map(\.key) == [finder])
check("with grouping off, the same two windows are two places",
      BarOrder.layout(windows: twoFinder, order: [], pinned: [], unit: .window).map(\.key)
      == ["\(finder)#1", "\(finder)#2"])
check("each of those places carries one window",
      BarOrder.layout(windows: twoFinder, order: [], pinned: [], unit: .window).map(\.windows.count) == [1, 1])
check("a window keeps its own place in the order, independent of its sibling",
      BarOrder.layout(windows: twoFinder,
                      order: ["\(finder)#2", "\(finder)#1"],
                      pinned: [],
                      unit: .window).map(\.key) == ["\(finder)#2", "\(finder)#1"])
check("a window can be dragged past its own sibling, and only it moves",
      BarOrder.moved(["\(finder)#1", "\(finder)#2", "\(textEdit)#3"],
                     moving: "\(finder)#2",
                     before: "\(finder)#1") == ["\(finder)#2", "\(finder)#1", "\(textEdit)#3"])
check("every window of a pinned application is drawn in the pin colour",
      BarOrder.layout(windows: [window(1, 10, finder), window(2, 10, textEdit)],
                      order: [], pinned: [finder], unit: .window).map(\.isPinned) == [true, false])
check("a pinned application with no windows still has its icon, under the application's own key",
      BarOrder.layout(windows: [window(2, 10, textEdit)], order: [], pinned: [finder], unit: .window)
      .map(\.key) == ["\(textEdit)#2", finder])
check("and that icon is drawn as the application alone",
      BarOrder.layout(windows: [window(2, 10, textEdit)], order: [], pinned: [finder], unit: .window)
      .last.map { $0.windows.isEmpty && $0.isPinned } == true)

print("where a drag lands")
let places = [("a", CGRect(x: 0, y: 0, width: 40, height: 32)),
              ("b", CGRect(x: 44, y: 0, width: 40, height: 32)),
              ("c", CGRect(x: 88, y: 0, width: 40, height: 32))]
check("a pointer left of everything puts the drag in front of the first button",
      BarOrder.drop(forX: 2, places: places, dragging: "z") == .before("a"))
check("a pointer short of a button's middle still belongs to the button before it",
      BarOrder.drop(forX: 30, places: places, dragging: "z") == .before("b"))
check("crossing a button's middle takes the drag in front of that button",
      BarOrder.drop(forX: 66, places: places, dragging: "z") == .before("c"))
check("the gap between two buttons is not dead ground",
      BarOrder.drop(forX: 42, places: places, dragging: "z") == .before("b"))
check("past the last button's middle the drag goes to the end of the bar",
      BarOrder.drop(forX: 120, places: places, dragging: "z") == .last)
check("with one button left to pass, past its middle is still the end",
      BarOrder.drop(forX: 50, places: [("a", CGRect(x: 0, y: 0, width: 40, height: 32))],
                    dragging: "z") == .last)
check("a bar with nothing else on it has nowhere to put the drag",
      BarOrder.drop(forX: 10, places: [], dragging: "z") == .nowhere)

// An application with two windows has two buttons and one place: they count together, from the
// outer edges, and the buttons of the entry being dragged count for nothing.
let twoWindows = [("a", CGRect(x: 0, y: 0, width: 40, height: 32)),
                  ("b", CGRect(x: 44, y: 0, width: 40, height: 32)),
                  ("b", CGRect(x: 88, y: 0, width: 40, height: 32))]
check("a two-window application is one place, taken from its outer edges",
      BarOrder.drop(forX: 70, places: twoWindows, dragging: "a") == .before("b"))
check("past both of its buttons the drag goes to the end",
      BarOrder.drop(forX: 130, places: twoWindows, dragging: "a") == .last)
check("the dragged entry's own buttons are not somewhere to land, so past the only other button the drag goes last",
      BarOrder.drop(forX: 40, places: twoWindows, dragging: "b") == .last)
check("and that holds for a pointer past both of the dragged entry's own buttons",
      BarOrder.drop(forX: 130, places: twoWindows, dragging: "b") == .last)
check("short of the only other button's middle it goes in front of that button",
      BarOrder.drop(forX: 10, places: twoWindows, dragging: "b") == .before("a"))

print("full-screen Spaces")
check("a full-screen Space takes the bar away by default",
      Occlusion.takesBarAway(CGRect(x: 0, y: 0, width: 1470, height: 32), windows: [], fullscreen: true,
                             mode: .stayOnTop) == true)
check("and keeps it when the user asked to stay, even over a full-screen window",
      Occlusion.takesBarAway(CGRect(x: 0, y: 0, width: 1470, height: 32),
                             windows: [CGRect(x: 0, y: 33, width: 1470, height: 923)],
                             fullscreen: true, mode: .stayOnTop,
                             stepsAsideForFullScreen: false) == false)
check("an ordinary window over the strip still takes it away in step-aside mode",
      Occlusion.takesBarAway(CGRect(x: 0, y: 0, width: 1470, height: 32),
                             windows: [CGRect(x: 100, y: 0, width: 800, height: 300)],
                             fullscreen: false, mode: .stepAside,
                             stepsAsideForFullScreen: false) == true)

check("a window on another display is not fullscreen here",
      Occlusion.reachesTopOfDisplay(CGRect(x: 0, y: 32, width: 1470, height: 891),
                                    display: CGRect(x: 1470, y: 0, width: 1135, height: 789)) == false)
check("a window over this display is fullscreen here",
      Occlusion.reachesTopOfDisplay(CGRect(x: 1470, y: 0, width: 1135, height: 789),
                                    display: CGRect(x: 1470, y: 0, width: 1135, height: 789)))
check("a window across both displays is fullscreen on both",
      Occlusion.reachesTopOfDisplay(CGRect(x: 0, y: 0, width: 2605, height: 956),
                                    display: CGRect(x: 0, y: 0, width: 1470, height: 956))
      && Occlusion.reachesTopOfDisplay(CGRect(x: 0, y: 0, width: 2605, height: 956),
                                       display: CGRect(x: 1470, y: 0, width: 1135, height: 789)))

print("putting a window back")
let barCut = CGRect(x: 1470, y: 197, width: 1135, height: 727)   // bottom on the iPad bar's top edge
check("a frame that already stops at the bar is put back untouched",
      Zoom.restored(CGRect(x: 1600, y: 300, width: 800, height: 400), limit: barCut)
        == CGRect(x: 1600, y: 300, width: 800, height: 400))
check("a remembered frame that reaches under the bar is cut at it",
      Zoom.restored(CGRect(x: 1470, y: 197, width: 1135, height: 759), limit: barCut)
        == CGRect(x: 1470, y: 197, width: 1135, height: 727))
check("a remembered frame below the bar's edge keeps its width and its top",
      Zoom.restored(CGRect(x: 1500, y: 800, width: 600, height: 156), limit: barCut)
        == CGRect(x: 1500, y: 800, width: 600, height: 124))

print("which display a click is on")
let screenFrames = [CGRect(x: 0, y: 0, width: 1470, height: 956),
                    CGRect(x: 1470, y: 0, width: 1135, height: 789)]
check("a click on the main display is on the main display",
      Zoom.display(containing: CGPoint(x: 700, y: 900), displays: screenFrames, mainMaxY: 956) == 0)
check("a click near the top of a second display is on that display",
      Zoom.display(containing: CGPoint(x: 2000, y: 210), displays: screenFrames, mainMaxY: 956) == 1)
check("a click low on a second display is on that display too, not on none",
      Zoom.display(containing: CGPoint(x: 2000, y: 900), displays: screenFrames, mainMaxY: 956) == 1)
check("a click below every display is on none",
      Zoom.display(containing: CGPoint(x: 2000, y: 1000), displays: screenFrames, mainMaxY: 956) == nil
      && Zoom.display(containing: CGPoint(x: 3000, y: 200), displays: screenFrames, mainMaxY: 956) == nil)

print("per-application volume")
check("a bundle with no level of its own is at full volume", AppVolume.level(for: "com.a", in: [:]) == 1)
check("a level is clamped to what a slider can say",
      AppVolume.level(for: "com.a", in: ["com.a": 1.4]) == 1
          && AppVolume.level(for: "com.a", in: ["com.a": -0.2]) == 0)
check("full volume is not worth saving", !AppVolume.worthSaving(1) && !AppVolume.worthSaving(0.9995))
check("anything else is", AppVolume.worthSaving(0.5) && AppVolume.worthSaving(0))

let playing = AudioApp(bundleID: "com.play", name: "Play", icon: nil, pids: [1], playing: true)
let playingLater = AudioApp(bundleID: "com.other", name: "Aardvark", icon: nil, pids: [2], playing: true)
let quietWithLevel = AudioApp(bundleID: "com.quiet", name: "Quiet", icon: nil, pids: [3], playing: false)
let quietPlain = AudioApp(bundleID: "com.plain", name: "Plain", icon: nil, pids: [4], playing: false)
// Every running application gets a row — that is what a Windows mixer shows — and the ones making a
// sound come first, because that is the row you are reaching for.
check("a row for every running application, the ones playing first",
      AppVolume.rows(running: [quietPlain, quietWithLevel, playing, playingLater],
                     saved: [:]).map(\.bundleID) == ["com.other", "com.play", "com.plain", "com.quiet"])
check("one row per application, whatever the list repeats",
      AppVolume.rows(running: [playing, playing, quietPlain], saved: [:]).map(\.bundleID)
          == ["com.play", "com.plain"])
// A level set for an application that is not running is still worth showing, so it can be put back
// without waiting for the application to open.
check("a level with no application to attach it to is listed on its own",
      AppVolume.asleep(running: [playing], saved: ["com.gone": 0.3, "com.play": 0.4])
          .map(\.bundleID) == ["com.gone"])
check("and full volume is not one of them",
      AppVolume.asleep(running: [], saved: ["com.gone": 1]).isEmpty)

var mix: Float = 0.25
AppVolume.add(1, at: 0.5, to: &mix)
check("a level scales what it is given, into what is already there", mix == 0.75)
var silent: Float = 0.25
AppVolume.add(1, at: 0, to: &silent)
check("a level of zero leaves silence behind", silent == 0.25)

print("the tray")
let finderApp = Tray.Candidate(pid: 1, bundle: "com.apple.finder", isRegular: true)
let quickTime = Tray.Candidate(pid: 2, bundle: "com.apple.QuickTimePlayerX", isRegular: true)
let helper = Tray.Candidate(pid: 3, bundle: "com.example.helper", isRegular: false)
let theBar = Tray.Candidate(pid: 5, bundle: "dev.mybar.app", isRegular: false)

check("an application with no window goes in the tray",
      Tray.visible([quickTime], covered: [], pinned: [], own: 5, includeFinder: false) == [2])
check("an application with a window on the bar does not",
      Tray.visible([quickTime], covered: [2], pinned: [], own: 5, includeFinder: false) == [])
check("the bar itself never appears",
      Tray.visible([theBar], covered: [], pinned: [], own: 5, includeFinder: false) == [])
check("a background helper never appears",
      Tray.visible([helper], covered: [], pinned: [], own: 5, includeFinder: false) == [])
check("a pinned application leaves the tray for its place in the row",
      Tray.visible([quickTime], covered: [], pinned: ["com.apple.QuickTimePlayerX"], own: 5,
                   includeFinder: false) == [])
check("Finder is left out unless it is asked for",
      Tray.visible([finderApp], covered: [], pinned: [], own: 5, includeFinder: false) == []
      && Tray.visible([finderApp], covered: [], pinned: [], own: 5, includeFinder: true) == [1])
check("the order the applications arrive in is kept",
      Tray.visible([quickTime, finderApp], covered: [], pinned: [], own: 5, includeFinder: true) == [2, 1])

print("the desktops")
check("a window on the desktop in front keeps its button",
      Spaces.isOnActiveSpace(drawn: true, spaces: [1], active: 1))
check("a window on another desktop gives its button up",
      !Spaces.isOnActiveSpace(drawn: false, spaces: [280], active: 1))
check("a window the window server puts here but is not drawing — minimized — keeps its button",
      Spaces.isOnActiveSpace(drawn: false, spaces: [1], active: 1))
check("a window pinned to this desktop and the next one keeps its button",
      Spaces.isOnActiveSpace(drawn: false, spaces: [1, 280], active: 1))
check("a window nothing can place keeps its button rather than becoming unreachable",
      Spaces.isOnActiveSpace(drawn: false, spaces: [], active: 1))
check("a drawn window on another display's desktop keeps its button",
      Spaces.isOnActiveSpace(drawn: true, spaces: [48], active: 1))

// Where the screen is. The window on top of the window server's list speaks for the desktop being
// looked at, because the list is not filtered by Space.
func onTop(_ pid: pid_t, side: CGFloat = 900, spaces: [UInt64]) -> Spaces.Sheet {
    Spaces.Sheet(pid: pid, layer: 0, side: side, spaces: spaces)
}
check("the window on top on this desktop says the screen shows it",
      Spaces.topWindowIsOn(1, among: [onTop(2, spaces: [1])], own: 9) == true)
check("the window on top on another desktop says the screen does not",
      Spaces.topWindowIsOn(1, among: [onTop(2, spaces: [280])], own: 9) == false)
check("the bar's own window is not what the screen shows",
      Spaces.topWindowIsOn(1, among: [onTop(9, spaces: [280]), onTop(2, spaces: [1])], own: 9) == true)
check("a menu bar strip or a palette cannot speak for a desktop",
      Spaces.topWindowIsOn(1, among: [onTop(2, side: 32, spaces: [1])], own: 9) == nil)
check("a window the window server cannot place leaves the screen alone",
      Spaces.topWindowIsOn(1, among: [onTop(2, spaces: [])], own: 9) == nil)

print("applications on other desktops")
func sheet(_ pid: pid_t, layer: Int = 0, side: CGFloat = 400, spaces: [UInt64]) -> Spaces.Sheet {
    Spaces.Sheet(pid: pid, layer: layer, side: side, spaces: spaces)
}
check("an application whose only window is on another desktop is named",
      Spaces.onOtherDesktops([sheet(2, spaces: [280])], among: [2], active: 1) == [2])
check("one whose window is on this desktop is not",
      Spaces.onOtherDesktops([sheet(2, spaces: [1])], among: [2], active: 1) == [])
check("a window that sits on every desktop keeps the application out of the answer",
      Spaces.onOtherDesktops([sheet(2, spaces: [1, 280])], among: [2], active: 1) == [])
check("a popover or a helper window does not count as a window",
      Spaces.onOtherDesktops([sheet(2, side: 20, spaces: [280])], among: [2], active: 1) == [])
check("a window on a layer of its own does not count",
      Spaces.onOtherDesktops([sheet(2, layer: 25, spaces: [280])], among: [2], active: 1) == [])
check("a window the window server cannot place does not count",
      Spaces.onOtherDesktops([sheet(2, spaces: [])], among: [2], active: 1) == [])
check("one window on another desktop names the application, whatever else it holds",
      Spaces.onOtherDesktops([sheet(2, spaces: [280]), sheet(2, spaces: [1])],
                             among: [2], active: 1) == [2])
check("an application that is not a candidate is ignored",
      Spaces.onOtherDesktops([sheet(9, spaces: [280])], among: [2], active: 1) == [])

print("which screen a window is on")
let builtIn = CGRect(x: 0, y: 0, width: 1470, height: 956)
let sidecar = CGRect(x: 1470, y: 0, width: 1135, height: 789)
let bothScreens = [builtIn, sidecar]
check("a window wholly on the first screen is on the first screen",
      Bars.screen(of: CGRect(x: 100, y: 100, width: 600, height: 400), among: bothScreens) == 0)
check("a window wholly on the second screen is on the second screen",
      Bars.screen(of: CGRect(x: 1600, y: 100, width: 600, height: 400), among: bothScreens) == 1)
check("a window across both stays with the screen holding its middle",
      Bars.screen(of: CGRect(x: 1000, y: 100, width: 600, height: 400), among: bothScreens) == 0
      && Bars.screen(of: CGRect(x: 1400, y: 100, width: 600, height: 400), among: bothScreens) == 1)
check("a window wider than a screen but centred on it still belongs to it",
      Bars.screen(of: CGRect(x: 1500, y: 100, width: 2000, height: 400), among: bothScreens) == 1)
check("a window that is not on any screen is on none",
      Bars.screen(of: CGRect(x: 4000, y: 100, width: 300, height: 200), among: bothScreens) == nil)
check("a window that would not report a frame is on none",
      Bars.screen(of: .null, among: bothScreens) == nil
      && Bars.screen(of: .zero, among: bothScreens) == nil)
check("a window in the gap between two displays is on none of them",
      Bars.screen(of: CGRect(x: 1050, y: 100, width: 100, height: 100),
                  among: [CGRect(x: 0, y: 0, width: 1000, height: 800),
                          CGRect(x: 1200, y: 0, width: 1000, height: 800)]) == nil)
check("Accessibility's frame is flipped against the main display's top",
      Bars.cocoa(CGRect(x: 10, y: 20, width: 100, height: 50), mainMaxY: 956)
        == CGRect(x: 10, y: 886, width: 100, height: 50))

print("when a button has to be redrawn")
func facts(_ id: UInt, title: String = "window", front: Bool = false, minimized: Bool = false,
           frame: CGRect = CGRect(x: 0, y: 0, width: 800, height: 600)) -> Bars.Button {
    Bars.Button(TaskWindow(id: id, pid: 10, bundleID: nil, title: title, appName: "app", icon: nil,
                           isMinimized: minimized, isFrontmost: front, frame: frame,
                           element: AXUIElementCreateSystemWide()))
}
check("the same window in the same place is the same button",
      Bars.sameButton(facts(1), facts(1)))
check("a window dragged to another display is a change, even with nothing else moved",
      !Bars.sameButton(facts(1), facts(1, frame: CGRect(x: 2000, y: 100, width: 800, height: 600))))
check("a retitled window is a change", !Bars.sameButton(facts(1), facts(1, title: "other")))
check("a window coming to the front is a change", !Bars.sameButton(facts(1), facts(1, front: true)))
check("a minimized window is a change", !Bars.sameButton(facts(1), facts(1, minimized: true)))
check("a different window in the same place is a change", !Bars.sameButton(facts(1), facts(2)))

print("thumbnails")
let thumbFrame = CGRect(x: 100, y: 200, width: 400, height: 300)
func shot(_ id: UInt32, pid: pid_t = 7, frame: CGRect = thumbFrame,
          title: String = "Doc") -> ThumbnailCandidate {
    ThumbnailCandidate(id: id, pid: pid, frame: frame, title: title)
}
check("the window with the same frame and title is the one captured",
      ThumbnailPick.pick(pid: 7, frame: thumbFrame, title: "Doc",
                         among: [shot(1), shot(2, frame: thumbFrame.offsetBy(dx: 60, dy: 0))]) == 1)
check("a window of another application in the same place is not",
      ThumbnailPick.pick(pid: 7, frame: thumbFrame, title: "Doc",
                         among: [shot(3, pid: 9)]) == nil)
check("a title that changed while the pointer rested still finds the window by frame",
      ThumbnailPick.pick(pid: 7, frame: thumbFrame, title: "",
                         among: [shot(4, title: "Renamed")]) == 4)
check("with the frame moved, a title unique within the application is the answer",
      ThumbnailPick.pick(pid: 7, frame: thumbFrame, title: "Doc",
                         among: [shot(5, frame: thumbFrame.offsetBy(dx: 80, dy: 40))]) == 5)
check("two windows sharing a title and no matching frame is not an answer",
      ThumbnailPick.pick(pid: 7, frame: thumbFrame, title: "Doc",
                         among: [shot(6, frame: thumbFrame.offsetBy(dx: 80, dy: 0)),
                                 shot(7, frame: thumbFrame.offsetBy(dx: 160, dy: 0))]) == nil)
check("a palette-sized window is never captured",
      ThumbnailPick.pick(pid: 7, frame: CGRect(x: 100, y: 200, width: 20, height: 20), title: "Doc",
                         among: [shot(8, frame: CGRect(x: 100, y: 200, width: 20, height: 20))]) == nil)
check("frames are compared with a few points of slack",
      ThumbnailPick.pick(pid: 7, frame: thumbFrame, title: "Doc",
                         among: [shot(9, frame: thumbFrame.offsetBy(dx: 2, dy: 1))]) == 9)

print("quitting on the last window")
check("an application that has just lost its last window is quit",
      LastWindow.quitTargets(closed: [2], noWindows: [2], onScreen: [], own: 5) == [2])
check("one that still has a window of its own is not",
      LastWindow.quitTargets(closed: [2], noWindows: [], onScreen: [], own: 5) == [])
check("one the window server still draws a window for is not, even when Accessibility says it has none",
      LastWindow.quitTargets(closed: [2], noWindows: [2], onScreen: [2], own: 5) == [])
check("an application that never had a window on the bar is not touched",
      LastWindow.quitTargets(closed: [], noWindows: [2, 3], onScreen: [], own: 5) == [])
check("the bar never quits itself",
      LastWindow.quitTargets(closed: [5], noWindows: [5], onScreen: [], own: 5) == [])
check("two applications closing together come back in one order",
      LastWindow.quitTargets(closed: [9, 2], noWindows: [2, 9], onScreen: [], own: 5) == [2, 9])

print("what a click does")
check("a window that is not in front is brought forward",
      TaskWindow.click(minimized: false, frontmost: false, clickToMinimize: true) == .focus)
check("the window you are already looking at is sent away",
      TaskWindow.click(minimized: false, frontmost: true, clickToMinimize: true) == .minimize)
check("a minimized window always comes back, never further down",
      TaskWindow.click(minimized: true, frontmost: true, clickToMinimize: true) == .focus
      && TaskWindow.click(minimized: true, frontmost: false, clickToMinimize: true) == .focus)
check("with the toggle off a click only ever brings a window forward",
      TaskWindow.click(minimized: false, frontmost: true, clickToMinimize: false) == .focus)

print("access")
check("either switch turns contrast on",
      Access.highContrast(user: true, system: false)
      && Access.highContrast(user: false, system: true)
      && !Access.highContrast(user: false, system: false))
check("the bar is opaque when the system asks for less transparency",
      Access.opacity(user: 0.6, reduceTransparency: true) == 1)
check("and the slider is left alone when it does not",
      Access.opacity(user: 0.6, reduceTransparency: false) == 0.6)
check("a button is never narrower than the icon it holds",
      Access.iconButtonWidth(minimum: 20, iconSide: 24) == 36)
check("a wide minimum wins over the icon",
      Access.iconButtonWidth(minimum: 60, iconSide: 24) == 60)

check("the colour the wheel picked comes back exactly as it was",
      PinColour.hex(PinColour.nsColour("#4C8DFF")) == "#4C8DFF"
      && PinColour.hex(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)) == "#FF0000")
check("a colour written without the hash still reads",
      PinColour.hex(PinColour.nsColour("00FF00")) == "#00FF00")
check("a colour the defaults cannot use falls back instead of drawing nothing",
      PinColour.hex(PinColour.nsColour("nonsense")) == PinColour.fallback
      && PinColour.hex(PinColour.nsColour("#F00")) == PinColour.fallback)

check("pinning an app adds it to the pins", Pins.toggled(["a"], "b") == ["a", "b"])
check("pinning an app that is pinned already unpins it", Pins.toggled(["a", "b"], "a") == ["b"])

print("launcher")
let finderEntry = LauncherEntry(bundleID: "com.apple.finder", folder: "~", count: 2)
let terminalEntry = LauncherEntry(bundleID: "com.apple.Terminal", folder: "~/code", count: 3)
check("an entry survives the store and comes back whole",
      Launcher.decode(Launcher.encode([finderEntry, terminalEntry])) == [finderEntry, terminalEntry])
check("a preferences value that is not a list leaves an empty module",
      Launcher.decode("nonsense").isEmpty && Launcher.decode("").isEmpty)
check("an entry with no application is dropped before it can be pressed",
      Launcher.normalised([LauncherEntry(bundleID: "", folder: "~")]).isEmpty
      && Launcher.normalised([LauncherEntry(bundleID: "  ", folder: "~")]).isEmpty)
check("a count is held between one window and the ceiling",
      Launcher.normalised([LauncherEntry(bundleID: "a", folder: "~", count: 0)])[0].count == 1
      && Launcher.normalised([LauncherEntry(bundleID: "a", folder: "~", count: 99)])[0].count
         == Launcher.mostWindows)
check("more entries than chords are cut, not drawn without a key",
      Launcher.normalised((0..<20).map { LauncherEntry(bundleID: "app\($0)", folder: "~") }).count
      == Launcher.slots)

check("an entry with no chord of its own listens on its number",
      Launcher.chord(for: finderEntry, at: 0) == LauncherChord(key: Launcher.digits[0],
                                                              modifiers: Launcher.flags)
      && Launcher.chord(for: terminalEntry, at: 1) == LauncherChord(key: Launcher.digits[1],
                                                                    modifiers: Launcher.flags))
check("a chord pressed with exactly its modifiers is the shortcut",
      Launcher.matches(LauncherChord(key: 14, modifiers: [.maskCommand]),
                       key: 14, flags: [.maskCommand]))
check("the same key with another modifier is the application's",
      !Launcher.matches(LauncherChord(key: 14, modifiers: [.maskCommand]),
                        key: 14, flags: [.maskCommand, .maskShift])
      && !Launcher.matches(LauncherChord(key: 14, modifiers: [.maskCommand]),
                           key: 14, flags: [.maskControl, .maskCommand]))
check("a bare key is never a shortcut",
      !Launcher.matches(LauncherChord(key: 14, modifiers: [.maskCommand]), key: 14, flags: []))
check("Caps Lock and the function bit do not change the chord",
      Launcher.matches(LauncherChord(key: 14, modifiers: [.maskCommand]),
                       key: 14, flags: [.maskCommand, .maskAlphaShift, .maskSecondaryFn]))
check("a recorded chord survives the store and is read back",
      Launcher.decode(Launcher.encode([LauncherEntry(bundleID: "a", folder: "~", count: 1,
                                                     keyCode: 14, modifiers: CGEventFlags.maskCommand.rawValue)]))
      .first.map { Launcher.chord(for: $0, at: 3) } == LauncherChord(key: 14, modifiers: [.maskCommand]))

check("home is the folder of an entry that names none",
      Launcher.folder("") == URL(fileURLWithPath: NSHomeDirectory())
      && Launcher.folder("~") == URL(fileURLWithPath: NSHomeDirectory()))
check("a tilde is a real path",
      Launcher.folder("~/Desktop") == URL(fileURLWithPath: NSHomeDirectory() + "/Desktop"))
check("home reads as a tilde and a stranger's folder keeps its path",
      Launcher.shortened(NSHomeDirectory()) == "~"
      && Launcher.shortened(NSHomeDirectory() + "/Desktop") == "~/Desktop"
      && Launcher.shortened("/tmp") == "/tmp")
check("a chord is written the way a menu writes one",
      Launcher.title(LauncherChord(key: Launcher.digits[0], modifiers: Launcher.flags)) == "⌃⌥1"
      && Launcher.title(LauncherChord(key: 14, modifiers: [.maskCommand])) == "⌘" + Launcher.keyName(14)
      && Launcher.title(LauncherChord(key: 17, modifiers: [.maskControl, .maskAlternate,
                                                          .maskShift, .maskCommand])) == "⌃⌥⇧⌘" + Launcher.keyName(17))
check("a bare host grows the https:// it must have meant",
      Launcher.address("google.com") == URL(string: "https://google.com")
      && Launcher.address("  example.com/a?b=1 ") == URL(string: "https://example.com/a?b=1"))
check("an address that says how to open itself is left alone",
      Launcher.address("https://example.com/x") == URL(string: "https://example.com/x")
      && Launcher.address("http://example.com") == URL(string: "http://example.com")
      && Launcher.address("mailto:someone@example.com") == URL(string: "mailto:someone@example.com"))
check("an empty address is not an address",
      Launcher.address(nil) == nil && Launcher.address("") == nil && Launcher.address("   ") == nil)
check("the address a row shows is the one without its scheme",
      Launcher.shortenedAddress("https://google.com") == "google.com"
      && Launcher.shortenedAddress("http://example.com/x") == "example.com/x"
      && Launcher.shortenedAddress("google.com") == "google.com")
let addressEntry = LauncherEntry(bundleID: "net.imput.helium", folder: "~", count: 1,
                                 url: "google.com", newWindow: true)
check("an address entry survives the store with its window switch",
      Launcher.decode(Launcher.encode([addressEntry])).first == addressEntry)

check("the keys that are not letters are still named",
      Launcher.keyName(53) == "Esc" && Launcher.keyName(49) == "Space")
check("a letter is named by the layout, not by a table",
      Launcher.keyName(14).count == 1)

if failures == 0 {
    print("all tests passed")
} else {
    print("\(failures) failure(s)")
    exit(1)
}
