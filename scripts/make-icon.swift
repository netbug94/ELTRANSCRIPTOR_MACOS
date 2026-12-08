// Draws ElTranscriptor's icon: a voice (waveform) becoming text (lines).
// Usage: swift scripts/make-icon.swift OUTPUT.iconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func pill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
    color.setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: min(w, h) / 2, yRadius: min(w, h) / 2).fill()
}

/// Drawn on a 1024-point canvas, scaled to `pixels`.
func render(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let scale = NSAffineTransform()
    scale.scale(by: CGFloat(pixels) / 1024)
    scale.concat()

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(red: 0.93, green: 0.30, blue: 0.20, alpha: 1),
               ending: NSColor(red: 0.99, green: 0.62, blue: 0.18, alpha: 1))!.draw(in: tile, angle: 90)

    // Waveform on top.
    for (i, height) in [90, 190, 300, 210, 340, 170, 80].enumerated() {
        let h = CGFloat(height)
        pill(232 + CGFloat(i) * 86, 625 - h / 2, 46, h, .white)
    }
    // Transcript lines underneath.
    pill(232, 340, 560, 54, .white)
    pill(232, 240, 380, 54, NSColor.white.withAlphaComponent(0.6))

    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
