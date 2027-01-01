import AppKit

// Render the master artwork into each of the ten macOS icon representations.
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let artwork = NSImage(contentsOfFile: "Assets/AppIcon.png")!
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current?.imageInterpolation = .high
        let edge = CGFloat(pixels) * 0.92
        let factor = edge / max(artwork.size.width, artwork.size.height)
        let w = artwork.size.width * factor
        let h = artwork.size.height * factor
        artwork.draw(in: NSRect(x: (CGFloat(pixels) - w) / 2, y: (CGFloat(pixels) - h) / 2, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name))
    }
}
