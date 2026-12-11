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

if failures == 0 {
    print("all ordering tests passed")
} else {
    print("\(failures) failure(s)")
    exit(1)
}
