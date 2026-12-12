import CoreGraphics

/// One window as the window server describes it.
struct ThumbnailCandidate: Equatable {
    let id: UInt32
    let pid: pid_t
    let frame: CGRect
    let title: String
}

/// Which on-screen window belongs to a window the bar is showing.
///
/// The bar knows a window through Accessibility — its process, its frame, its title — and a picture of
/// it needs the window server's own id for that same window. Neither side carries the other's
/// identity, so the match is made on what they do share: the process, and then the frame, because a
/// title can be empty, duplicated by a second window of the same application, or change while the
/// pointer is on the button.
enum ThumbnailPick {
    /// Points of slack when comparing frames: Accessibility and the window server round differently,
    /// and a window that is being dragged has its frame updated in both places at slightly different
    /// moments.
    static let tolerance: CGFloat = 4
    /// A window smaller than this is a palette or a shadow, not something worth a picture of.
    static let minimumSide: CGFloat = 40

    static func pick(pid: pid_t, frame: CGRect, title: String,
                     among candidates: [ThumbnailCandidate]) -> UInt32? {
        let mine = candidates.filter {
            $0.pid == pid && $0.frame.width >= minimumSide && $0.frame.height >= minimumSide
        }
        guard !mine.isEmpty else { return nil }

        let sameFrame = mine.filter {
            abs($0.frame.minX - frame.minX) <= tolerance
                && abs($0.frame.minY - frame.minY) <= tolerance
                && abs($0.frame.width - frame.width) <= tolerance
                && abs($0.frame.height - frame.height) <= tolerance
        }
        if !sameFrame.isEmpty {
            if !title.isEmpty, let exact = sameFrame.first(where: { $0.title == title }) { return exact.id }
            // Frames agree and no title does: the largest is the window, not the sheet on top of it.
            return sameFrame.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }?.id
        }

        // No frame in common — the window moved between the bar's poll and the ask. A title that is
        // unique within the application is still an answer; two windows sharing one is not.
        if !title.isEmpty {
            let sameTitle = mine.filter { $0.title == title }
            if sameTitle.count == 1 { return sameTitle[0].id }
        }
        return nil
    }
}
