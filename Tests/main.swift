import ApplicationServices
import Foundation

// Ordering is the one piece of myBar with a rule worth pinning down: the accessibility API
// reports an app's windows front-to-back, so the window you focus arrives first. Feeding that
// straight to the bar made buttons jump around. Run with scripts/test.sh.

func window(_ id: UInt, _ pid: pid_t) -> TaskWindow {
    TaskWindow(
        id: id,
        pid: pid,
        title: "window \(id)",
        appName: "app \(pid)",
        icon: nil,
        isMinimized: false,
        isFrontmost: false,
        frame: nil,
        element: AXUIElementCreateSystemWide()
    )
}

var failures = 0

func check(_ name: String, _ got: [UInt], _ want: [UInt]) {
    if got == want {
        print("  ok    \(name)")
    } else {
        failures += 1
        print("  FAIL  \(name): got \(got), want \(want)")
    }
}

func check(_ name: String, _ ok: Bool) {
    if ok {
        print("  ok    \(name)")
    } else {
        failures += 1
        print("  FAIL  \(name)")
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

// The bar hides when an application fills the display. Zoomed windows are the case that must
// not trigger it: they stop at the menu bar, which is exactly what tells them apart.
print("fullscreen")
let display = CGRect(x: 0, y: 0, width: 1470, height: 956)
func box(_ width: CGFloat, _ height: CGFloat, _ x: CGFloat = 0, _ y: CGFloat = 0) -> CGRect {
    CGRect(x: x, y: y, width: width, height: height)
}
check("a window the size of the display counts", Fullscreen.covers(box(1470, 956), display))
check("a zoomed window that leaves the menu bar alone does not",
      !Fullscreen.covers(box(1470, 931), display))
check("a full-height window on another display does not",
      !Fullscreen.covers(box(1470, 956, 1470, 0), display))
check("a window one point inside the edges still counts",
      Fullscreen.covers(box(1468, 954, 1, 1), display))
check("a window dragged well off the edge does not",
      !Fullscreen.covers(box(1470, 956, -40, 0), display))

// Windows run under the bar, so the bar steps aside when one is sitting on it. A window that ends
// exactly at the bar's top edge has not touched it.
print("overlap")
check("a window reaching the bottom edge touches the bar",
      Overlap.touches(CGRect(x: 100, y: 0, width: 600, height: 400), screen: display, barHeight: 40))
check("a window that ends at the bar's top edge does not",
      !Overlap.touches(CGRect(x: 100, y: 40, width: 600, height: 400), screen: display, barHeight: 40))
check("a window flush above the bar does not",
      !Overlap.touches(CGRect(x: 0, y: 923, width: 1470, height: 33), screen: display, barHeight: 40))
check("a full-height window touches the bar",
      Overlap.touches(CGRect(x: 0, y: 0, width: 1470, height: 956), screen: display, barHeight: 40))
check("a window on another display does not",
      !Overlap.touches(CGRect(x: 1470, y: 0, width: 1920, height: 400), screen: display, barHeight: 40))

if failures == 0 {
    print("all tests passed")
} else {
    print("\(failures) failure(s)")
    exit(1)
}
