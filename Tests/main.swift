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

if failures == 0 {
    print("all tests passed")
} else {
    print("\(failures) failure(s)")
    exit(1)
}
