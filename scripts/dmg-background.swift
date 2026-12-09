// Draws the installer window's background: an arrow from the app to Applications.
// Usage: swift scripts/dmg-background.swift OUTPUT.tiff
import AppKit

let size = NSSize(width: 600, height: 400)

func render(scale: Int) -> NSBitmapImageRep {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600 * scale, pixelsHigh: 400 * scale,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

    // Light, so Finder's black icon labels stay readable.
    NSGradient(starting: NSColor(white: 0.93, alpha: 1), ending: .white)!.draw(in: NSRect(origin: .zero, size: size), angle: 90)

    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 250, y: 210))
    arrow.line(to: NSPoint(x: 345, y: 210))
    arrow.move(to: NSPoint(x: 322, y: 232))
    arrow.line(to: NSPoint(x: 347, y: 210))
    arrow.line(to: NSPoint(x: 322, y: 188))
    arrow.lineWidth = 9
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(red: 0.95, green: 0.42, blue: 0.19, alpha: 1).setStroke()
    arrow.stroke()

    let text = "Drag El Transcriptor onto Applications" as NSString
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 17, weight: .medium), .foregroundColor: NSColor(white: 0.25, alpha: 1),
    ]
    text.draw(at: NSPoint(x: (600 - text.size(withAttributes: attributes).width) / 2, y: 60), withAttributes: attributes)

    NSGraphicsContext.restoreGraphicsState()
    return bitmap
}

// One file holding both resolutions, so it is sharp on Retina screens.
let data = NSBitmapImageRep.representationOfImageReps(in: [render(scale: 1), render(scale: 2)], using: .tiff, properties: [:])!
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
