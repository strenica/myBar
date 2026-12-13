import AppKit
import CoreGraphics
import Foundation

// myBar's icon, drawn rather than exported from a design tool, so it is reproducible from this file:
// scripts/make-icon.sh runs it and hands the result to iconutil.
//
// The subject is the bar itself. A strip is clipped into the bottom edge of the square, the way the bar
// is clipped into the bottom edge of the screen — it runs past both corners rather than sitting inside
// the art. Three equal window tiles stand on the strip, because the whole point of the bar is that every
// window gets one and they are all the same size; the middle one is the accent blue of a focused
// button. Everything else is quiet: an ink square, a strip a shade lighter, three tiles.

private enum Ink {
    static let backdropTop = CGColor(red: 0.094, green: 0.122, blue: 0.157, alpha: 1)      // #181F28
    static let backdropBottom = CGColor(red: 0.043, green: 0.059, blue: 0.078, alpha: 1)   // #0B0F14
    static let stripTop = CGColor(red: 0.208, green: 0.251, blue: 0.306, alpha: 1)         // #35404E
    static let stripBottom = CGColor(red: 0.129, green: 0.161, blue: 0.200, alpha: 1)      // #212933
    static let stripEdge = CGColor(red: 0.337, green: 0.388, blue: 0.451, alpha: 0.9)      // #566373
    static let paper = CGColor(red: 0.945, green: 0.941, blue: 0.925, alpha: 1)            // #F1F0EC
    static let accent = CGColor(red: 0.298, green: 0.553, blue: 1.0, alpha: 1)             // #4C8DFF
}

/// A superellipse — the shape a macOS icon is, rather than a rounded rectangle, whose corners turn too
/// fast and read as a different family at 512 pt.
private func squircle(in rect: CGRect, exponent: CGFloat = 5, samples: Int = 720) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2
    func point(_ t: CGFloat) -> CGPoint {
        let c = cos(t), s = sin(t)
        return CGPoint(
            x: rect.midX + a * pow(abs(c), 2 / exponent) * (c < 0 ? -1 : 1),
            y: rect.midY + b * pow(abs(s), 2 / exponent) * (s < 0 ? -1 : 1)
        )
    }
    path.move(to: point(0))
    for step in 1...samples {
        path.addLine(to: point(CGFloat(step) / CGFloat(samples) * 2 * .pi))
    }
    path.closeSubpath()
    return path
}

private func gradient(_ context: CGContext, from top: CGColor, to bottom: CGColor, in rect: CGRect) {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ramp = CGGradient(colorsSpace: space, colors: [bottom, top] as CFArray, locations: [0, 1])
    else { return }
    context.saveGState()
    context.clip(to: rect)
    context.drawLinearGradient(ramp, start: CGPoint(x: rect.midX, y: rect.minY),
                               end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
    context.restoreGState()
}

/// The whole icon at one size, in pixels.
func drawIcon(pixels: Int) -> CGImage? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }

    // Everything below is written in the 1024 pt grid macOS asks for, then scaled: one set of numbers
    // for every size, so the small ones are the big one, reduced, and not a redrawn cousin.
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    context.setAllowsAntialiasing(true)

    // 824 of 1024, the room macOS leaves for the shadow around an icon.
    let art = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = squircle(in: art)

    // A shadow only where there are pixels to spend on it. At 16 and 32 it is mud.
    if pixels >= 128 {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24,
                          color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.32))
        context.addPath(shape)
        context.setFillColor(Ink.backdropBottom)
        context.fillPath()
        context.restoreGState()
    }

    context.saveGState()
    context.addPath(shape)
    context.clip()
    gradient(context, from: Ink.backdropTop, to: Ink.backdropBottom, in: art)
    if let space = CGColorSpace(name: CGColorSpace.sRGB),
       let glow = CGGradient(colorsSpace: space,
                             colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.07),
                                      CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                             locations: [0, 1]) {
        context.drawRadialGradient(glow, startCenter: CGPoint(x: art.midX, y: art.minY + 620),
                                   startRadius: 0, endCenter: CGPoint(x: art.midX, y: art.minY + 620),
                                   endRadius: 430, options: [])
    }

    // The strip: the bar, at the bottom edge, running past both corners. It is a surface in front of the
    // screen, which is what the shadow under its edge is for — the bar draws over a window, it is not
    // painted onto one.
    let strip = CGRect(x: art.minX, y: art.minY, width: art.width, height: 300)
    context.saveGState()
    context.clip(to: CGRect(x: strip.minX, y: strip.maxY, width: strip.width, height: 34))
    if let space = CGColorSpace(name: CGColorSpace.sRGB),
       let cast = CGGradient(colorsSpace: space,
                             colors: [CGColor(red: 0, green: 0, blue: 0, alpha: 0.38),
                                      CGColor(red: 0, green: 0, blue: 0, alpha: 0)] as CFArray,
                             locations: [0, 1]) {
        context.drawLinearGradient(cast, start: CGPoint(x: strip.minX, y: strip.maxY),
                                   end: CGPoint(x: strip.minX, y: strip.maxY + 34), options: [])
    }
    context.restoreGState()
    gradient(context, from: Ink.stripTop, to: Ink.stripBottom, in: strip)
    context.setFillColor(Ink.stripEdge)
    context.fill(CGRect(x: strip.minX, y: strip.maxY - 4, width: strip.width, height: 4))

    // Three window buttons, the same size because every window gets one. Gap and side were chosen so
    // the three reach a little over half the width: enough to read as a row, not so much that they
    // crowd the corners the strip runs into.
    let side: CGFloat = 150
    let gap: CGFloat = 42
    let middle = CGPoint(x: art.midX, y: strip.midY + 16)
    for (index, offset) in [-1, 0, 1].enumerated() {
        let centre = CGPoint(x: middle.x + CGFloat(offset) * (side + gap), y: middle.y)
        let tile = CGRect(x: centre.x - side / 2, y: centre.y - side / 2, width: side, height: side)
        let radius: CGFloat = 36
        let path = CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let focused = index == 1

        if focused {
            context.saveGState()
            context.setShadow(offset: .zero, blur: 30,
                              color: CGColor(red: 0.298, green: 0.553, blue: 1, alpha: 0.6))
            context.addPath(path)
            context.setFillColor(Ink.accent)
            context.fillPath()
            context.restoreGState()
        } else {
            context.addPath(path)
            context.setFillColor(Ink.paper)
            context.fillPath()
        }

        // A title bar across the top of each tile: at 512 it says "window", at 16 it is a shade.
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.16))
        context.fill(CGRect(x: tile.minX, y: tile.maxY - 38, width: tile.width, height: 38))
        context.restoreGState()
    }
    context.restoreGState()

    // A hair of light along the top edge, so the square has a surface rather than a silhouette.
    context.saveGState()
    context.addPath(shape)
    context.clip()
    context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
    context.setLineWidth(2)
    context.addPath(shape)
    context.strokePath()
    context.restoreGState()

    return context.makeImage()
}

// iconutil's names: the same pixel sizes appear twice, once 1x and once 2x of the size below it.
let entries: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
]

guard CommandLine.arguments.count > 1 else {
    FileHandle.standardError.write("usage: make-icon <output.iconset directory>\n".data(using: .utf8)!)
    exit(1)
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

for entry in entries {
    guard let image = drawIcon(pixels: entry.pixels) else {
        FileHandle.standardError.write("could not draw \(entry.name)\n".data(using: .utf8)!)
        exit(1)
    }
    let bitmap = NSBitmapImageRep(cgImage: image)
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write("could not encode \(entry.name)\n".data(using: .utf8)!)
        exit(1)
    }
    try data.write(to: directory.appendingPathComponent("\(entry.name).png"))
}
print("drew \(entries.count) images into \(directory.path)")
