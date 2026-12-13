import AppKit
import ScreenCaptureKit

/// One frame of a window, through ScreenCaptureKit — the only supported way to ask for a picture since
/// `CGWindowListCreateImage` was obsoleted in macOS 15.
///
/// Shared by the hover card and the switcher's preview layout. Both are latched onto a window the way
/// Accessibility describes it, both want the picture at a size they are going to draw rather than the
/// window's own, and neither may block anything, so the work is one function and the callers keep their
/// own pacing.
enum WindowShot {
    /// Pictures of whichever of these windows could be captured, keyed by the bar's window id.
    ///
    /// One `SCShareableContent` for the whole batch on purpose: the enumeration is the expensive part
    /// of a capture, and the preview layout asks for a panelful at once. A window that cannot be placed
    /// or refused the capture is simply missing from the answer, which is what the callers' fallbacks
    /// are for.
    static func capture(_ windows: [TaskWindow], fitting size: CGSize) async -> [UInt: CGImage] {
        guard !windows.isEmpty else { return [:] }
        do {
            guard !Task.isCancelled else { return [:] }
            // `onScreenWindowsOnly: false` on purpose: a minimized window is not on screen, and with the
            // flag on it was simply missing from the list. With it off, macOS rasterizes the window
            // anyway, so a minimized window gets a picture too — measured on a minimized TextEdit card:
            // 320x46 (title only) before, 320x238 with the picture after.
            let content = try await SCShareableContent.excludingDesktopWindows(true,
                                                                              onScreenWindowsOnly: false)
            let scale = await MainActor.run { NSScreen.main?.backingScaleFactor ?? 2 }
            let byNumber = Dictionary(content.windows.map { ($0.windowID, $0) },
                                      uniquingKeysWith: { first, _ in first })
            var perApplication: [pid_t: [SCWindow]] = [:]
            for pid in Set(windows.map(\.pid)) {
                perApplication[pid] = content.windows.filter { $0.owningApplication?.processID == pid }
            }
            var shots: [UInt: CGImage] = [:]
            for window in windows {
                guard !Task.isCancelled else { break }
                guard let target = pair(window, byNumber: byNumber, perApplication: perApplication)
                else { continue }

                // Capturing at the window's own size — 2940x1912 for a maximised window on a 2x display —
                // meant a 21 MB buffer, resampled down on every draw, for pixels that are never shown.
                let fit = min(1, min(size.width / max(1, target.frame.width),
                                     size.height / max(1, target.frame.height)))
                let config = SCStreamConfiguration()
                config.width = max(1, Int((target.frame.width * fit * scale).rounded()))
                config.height = max(1, Int((target.frame.height * fit * scale).rounded()))
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                let filter = SCContentFilter(desktopIndependentWindow: target)
                if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter,
                                                                           configuration: config) {
                    shots[window.id] = image
                }
            }
            return shots
        } catch {
            // Denied, or the permission went away between two presses: no pictures, and the layouts that
            // want one fall back to the application icon.
            return [:]
        }
    }

    /// Which of the window server's windows is this one.
    ///
    /// By the number Accessibility can be asked for, when it answers: that names the window exactly, and
    /// it is the difference between a picture of the window and a picture of its sibling — two maximized
    /// windows of one application share a frame, and the window server's titles are truncated, so the
    /// frame-and-title guess below has nothing left to tell them apart by. Measured on Helium: two
    /// windows at `0,33 1470x891`, exact ids 51 and 156, and the guess answered 156 for both.
    ///
    /// The guess is kept for the machines where the private symbol is missing, where it is all there ever
    /// was: a frame read now rather than from the poll, because a frame up to a poll old is how the card
    /// once showed the wrong window's picture when two windows had swapped places.
    private static func pair(_ window: TaskWindow, byNumber: [CGWindowID: SCWindow],
                             perApplication: [pid_t: [SCWindow]]) -> SCWindow? {
        if let number = AX.windowNumber(of: window.element), let exact = byNumber[number] {
            return exact
        }
        guard let frame = AX.frame(of: window.element),
              let mine = perApplication[window.pid] else { return nil }
        let candidates = mine.map {
            ThumbnailCandidate(id: $0.windowID, pid: window.pid, frame: $0.frame, title: $0.title ?? "")
        }
        guard let number = ThumbnailPick.pick(pid: window.pid, frame: frame, title: window.title,
                                              among: candidates) else { return nil }
        return byNumber[number]
    }
}
