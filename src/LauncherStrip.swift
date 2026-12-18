import AppKit
import SwiftUI

/// The launcher in the bar: one application icon per shortcut, in the order the chords are numbered.
///
/// A click is the chord — the same `Launcher.open`, so a button and Control-Option-2 cannot drift apart.
/// The icon is the application's own, and a bundle that has been moved is drawn as a generic one rather
/// than disappearing: a shortcut that vanishes without a word is worse than one that does nothing when
/// pressed.
struct LauncherStrip: View {
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(settings.launchers.enumerated()), id: \.element.id) { index, entry in
                button(entry, index: index)
            }
        }
    }

    private func button(_ entry: LauncherEntry, index: Int) -> some View {
        Button {
            Launcher.open(entry)
        } label: {
            Image(nsImage: Launcher.icon(for: entry.bundleID))
                .resizable()
                .interpolation(.high)
                .frame(width: 16, height: 16)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tooltip(entry, index: index))
        .accessibilityLabel("\(Launcher.title(Launcher.chord(for: entry, at: index))): open \(Launcher.name(for: entry.bundleID))")
    }

    /// The chord, what it opens, and where — the three things a row of identical icons cannot say.
    private func tooltip(_ entry: LauncherEntry, index: Int) -> String {
        let windows = entry.count == 1 ? "A window" : "\(entry.count) windows"
        let chord = Launcher.title(Launcher.chord(for: entry, at: index))
        let target = entry.url.map(Launcher.shortenedAddress) ?? Launcher.shortened(entry.folder)
        return "\(chord) — \(windows) of \(Launcher.name(for: entry.bundleID)) at \(target)"
    }
}
