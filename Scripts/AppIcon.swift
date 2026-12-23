// Build a text-only Wallplayer icon using the fonts supplied by macOS.
import AppKit
import CoreText
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func context(size: Int) -> CGContext {
    CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
              bytesPerRow: size * 4, space: sRGB,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    let rgb = [16, 8, 0].map { CGFloat((hex >> $0) & 255) / 255 }
    return CGColor(colorSpace: sRGB, components: rgb + [alpha])!
}

func drawArtwork() -> CGImage {
    let canvas = context(size: 1024)
    // Cubic corners ease into the straight sides of the icon.
    let tile = CGMutablePath()
    tile.move(to: CGPoint(x: 394, y: 100))
    tile.addLine(to: CGPoint(x: 630, y: 100))
    tile.addCurve(to: CGPoint(x: 924, y: 394), control1: CGPoint(x: 865, y: 100),
                  control2: CGPoint(x: 924, y: 159))
    tile.addLine(to: CGPoint(x: 924, y: 630))
    tile.addCurve(to: CGPoint(x: 630, y: 924), control1: CGPoint(x: 924, y: 865),
                  control2: CGPoint(x: 865, y: 924))
    tile.addLine(to: CGPoint(x: 394, y: 924))
    tile.addCurve(to: CGPoint(x: 100, y: 630), control1: CGPoint(x: 159, y: 924),
                  control2: CGPoint(x: 100, y: 865))
    tile.addLine(to: CGPoint(x: 100, y: 394))
    tile.addCurve(to: CGPoint(x: 394, y: 100), control1: CGPoint(x: 100, y: 159),
                  control2: CGPoint(x: 159, y: 100))
    tile.closeSubpath()

    canvas.saveGState()
    canvas.setShadow(offset: CGSize(width: 0, height: -13), blur: 25,
                     color: color(0x000000, 0.34))
    canvas.setFillColor(color(0x17171a))
    canvas.addPath(tile)
    canvas.fillPath()
    canvas.restoreGState()
    canvas.addPath(tile)
    canvas.clip()
    let colors = [color(0x27272a), color(0x121214)]
    let tint = CGGradient(colorsSpace: sRGB, colors: colors as CFArray, locations: nil)!
    canvas.drawLinearGradient(tint, start: CGPoint(x: 512, y: 924),
                              end: CGPoint(x: 512, y: 100), options: [])
    canvas.setLineWidth(5)
    canvas.setStrokeColor(color(0xffffff, 0.16))
    canvas.addPath(tile)
    canvas.strokePath()

    // Fit the word itself, excluding the system font's extra line spacing.
    let wordmark = NSAttributedString(string: "Wallplayer", attributes: [
        .font: NSFont.systemFont(ofSize: 164, weight: .bold, width: .condensed),
        .kern: -3.0,
        .foregroundColor: NSColor.white
    ])
    let line = CTLineCreateWithAttributedString(wordmark)
    let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
    let scale = 706 / bounds.width
    canvas.translateBy(x: 512, y: 512)
    canvas.scaleBy(x: scale, y: scale)
    canvas.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
    CTLineDraw(line, canvas)
    return canvas.makeImage()!
}

guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: swift Scripts/AppIcon.swift /path/to/AppIcon.icns")
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let sizes = [16, 32, 128, 256, 512]
guard let destination = CGImageDestinationCreateWithURL(
    output as CFURL, UTType.icns.identifier as CFString, sizes.count * 2, nil
) else {
    fatalError("Cannot create icon at \(output.path)")
}
let master = drawArtwork()
for size in sizes {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = context(size: pixels)
        bitmap.interpolationQuality = .high
        bitmap.draw(master, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        // DPI differentiates e.g. a 16pt Retina icon from a 32pt regular icon.
        let properties = [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale]
        CGImageDestinationAddImage(destination, bitmap.makeImage()!, properties as CFDictionary)
    }
}
guard CGImageDestinationFinalize(destination) else {
    fatalError("Failed to write \(output.path)")
}
