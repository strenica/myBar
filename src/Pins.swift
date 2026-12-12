import AppKit
import Foundation

/// The rules about pinned applications, as functions with no window server and no defaults in
/// them, so what a drag or a right-click means can be run and checked.
enum Pins {
    /// The windows split into the ones that belong to a pinned application, keyed by bundle
    /// identifier, and everything else in the order it was given.
    static func split(_ windows: [TaskWindow], pinned: [String])
        -> (pinned: [String: [TaskWindow]], loose: [TaskWindow]) {
        let pins = Set(pinned)
        var groups: [String: [TaskWindow]] = [:]
        var loose: [TaskWindow] = []
        for window in windows {
            if let bundle = window.bundleID, pins.contains(bundle) {
                groups[bundle, default: []].append(window)
            } else {
                loose.append(window)
            }
        }
        return (groups, loose)
    }

    /// The pins in order after dragging `moving` onto `target`: it takes the target's place.
    ///
    /// A pin already immediately before its target is left alone, because a drag reports the drop
    /// on the same neighbour on every mouse move and rewriting the defaults each time churns the
    /// bar under the pointer.
    static func moved(_ pins: [String], moving: String, before target: String) -> [String] {
        guard moving != target,
              let from = pins.firstIndex(of: moving),
              let to = pins.firstIndex(of: target),
              from + 1 != to else { return pins }
        var result = pins
        result.remove(at: from)
        // Taking an earlier pin out shifts the target one place to the left.
        result.insert(moving, at: from < to ? to - 1 : to)
        return result
    }

    /// The pins after pinning an application — or unpinning it, when it was pinned already.
    static func toggled(_ pins: [String], _ bundle: String) -> [String] {
        var result = pins
        if let index = result.firstIndex(of: bundle) {
            result.remove(at: index)
        } else {
            result.append(bundle)
        }
        return result
    }
}

/// The pin colour, kept as text in the defaults because a colour object is not a preference.
enum PinColour {
    /// A blue, which is what a pin reads as before anyone picks their own.
    static let fallback = "#4C8DFF"

    static func nsColour(_ hex: String) -> NSColor {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else {
            return nsColour(fallback)
        }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                       green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255,
                       alpha: 1)
    }

    static func hex(_ colour: NSColor) -> String {
        guard let srgb = colour.usingColorSpace(.sRGB) else { return fallback }
        let red = Int((srgb.redComponent * 255).rounded())
        let green = Int((srgb.greenComponent * 255).rounded())
        let blue = Int((srgb.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }
}
