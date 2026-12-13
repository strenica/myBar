import AppKit
import Combine
import IOKit.pwr_mgt

/// Keeps the Mac awake using power assertions — what `caffeinate -i -d` does under the hood —
/// rather than spawning `/usr/bin/caffeinate`. The assertions belong to this process, so they are
/// released when myBar quits or crashes and there is no child to reap.
///
/// The display assertion is what stops the screen going black: system-sleep prevention alone leaves
/// the user's "turn display off after N minutes" timer running, which reads as the feature doing
/// nothing at all. `keepDisplayAwake` turns it off for anyone who wants that.
final class Caffeine: ObservableObject {
    static let shared = Caffeine()

    @Published private(set) var isActive = false
    @Published private(set) var endsAt: Date?

    private var assertions: [IOPMAssertionID] = []
    private var expiry: Timer?
    private var ticker: Timer?
    /// The label the view was last told about, so the ticker stays quiet while the minute does not move.
    private var lastPublished: String?
    private var watching: AnyCancellable?

    private init() {
        // Which assertions to hold is decided where they are made, so a switch flipped while the cup
        // is filled has to make them again — without this the display half does nothing until the cup
        // is turned off and on, which is a control that lies about what it did.
        watching = Settings.shared.$keepDisplayAwake
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                // `@Published` fires in `willSet`; one turn later the value read is the new one.
                DispatchQueue.main.async {
                    guard let self, self.isActive else { return }
                    self.start(seconds: self.endsAt.map { max(1, $0.timeIntervalSinceNow) })
                }
            }
    }

    /// "9m", or nil when the wake state has no end.
    var remainingLabel: String? {
        guard let endsAt else { return nil }
        let seconds = max(0, Int(endsAt.timeIntervalSinceNow.rounded()))
        return seconds >= 60 ? "\(Int((Double(seconds) / 60).rounded(.up)))m" : "\(seconds)s"
    }

    func start(minutes: Int) {
        start(seconds: TimeInterval(minutes) * 60)
    }

    /// Pass nil for "until I turn it off".
    func start(seconds: TimeInterval?) {
        stop()

        var types = [kIOPMAssertionTypePreventUserIdleSystemSleep as String]
        if Settings.shared.keepDisplayAwake {
            types.append(kIOPMAssertionTypePreventUserIdleDisplaySleep as String)
        }
        let reason = "myBar keeps the Mac awake" as CFString
        for type in types {
            var id: IOPMAssertionID = 0
            let status = IOPMAssertionCreateWithName(
                type as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &id
            )
            if status == kIOReturnSuccess { assertions.append(id) }
        }
        guard !assertions.isEmpty else { return }

        isActive = true
        endsAt = seconds.map { Date().addingTimeInterval($0) }

        if let seconds {
            let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.stop() }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            expiry = timer
        }

        // Nothing to count down without a deadline, and the label is `nil` — a timer that wakes the
        // runloop four times a minute to publish an unchanged view is pure cost.
        guard seconds != nil else { return }

        // The label is minute-granular, so redraw four times a minute rather than every second — and
        // only when the minute it shows is a different one.
        let ticker = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            guard let self else { return }
            if let endsAt = self.endsAt, endsAt <= Date() {
                self.stop()
            } else if self.remainingLabel != self.lastPublished {
                self.lastPublished = self.remainingLabel
                self.objectWillChange.send()
            }
        }
        // The label counts minutes, so a second of slack costs nothing.
        ticker.tolerance = 1
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker
    }

    func stop() {
        expiry?.invalidate()
        expiry = nil
        ticker?.invalidate()
        ticker = nil
        for id in assertions { IOPMAssertionRelease(id) }
        assertions = []
        endsAt = nil
        if isActive { isActive = false }
    }

    func toggle() {
        if isActive { stop() } else { start(seconds: nil) }
    }
}
