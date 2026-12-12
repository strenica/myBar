import AppKit
import Foundation

/// What a pin is, as functions with no window server and no defaults in them: which applications
/// keep a place in the bar, and the colour it is drawn in. Where those places sit is `BarOrder`.
enum Pins {
    /// The pinned bundle ids after pinning an application — or unpinning it, when it was pinned
    /// already. Order is not this list's business; `Settings.barOrder` holds that.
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
