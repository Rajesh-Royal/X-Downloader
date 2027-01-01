import AppKit

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x: Double(pixels) / 1024, y: Double(pixels) / 1024)
        let shape = NSBezierPath(
            roundedRect: NSRect(x: 90, y: 90, width: 844, height: 844), xRadius: 192, yRadius: 192)
        NSGradient(
            starting: NSColor(srgbRed: 0.02, green: 0.25, blue: 0.38, alpha: 1),
            ending: NSColor(srgbRed: 0.04, green: 0.8, blue: 0.7, alpha: 1))!.draw(in: shape, angle: 66)
        func line(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ width: CGFloat, _ alpha: CGFloat) {
            let path = NSBezierPath()
            path.lineCapStyle = .round
            path.lineWidth = width
            path.move(to: NSPoint(x: a, y: b))
            path.line(to: NSPoint(x: c, y: d))
            NSColor.white.withAlphaComponent(alpha).setStroke()
            path.stroke()
        }
        line(512, 763, 512, 403, 86, 1)
        line(330, 650, 330, 590, 68, 0.6)
        line(694, 650, 694, 590, 68, 0.6)
        line(330, 518, 512, 348, 86, 1)
        line(694, 518, 512, 348, 86, 1)
        line(297, 229, 727, 229, 63, 0.95)
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name))
    }
}
