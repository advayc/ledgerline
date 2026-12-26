import AppKit

// A folded L around a highlighted ledger cell. Geometry is authored here and
// rendered at each native icon size to avoid interpolating thin details.
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
func rgb(_ n: Int) -> NSColor {
    NSColor(
        srgbRed: CGFloat((n >> 16) & 255) / 255, green: CGFloat((n >> 8) & 255) / 255,
        blue: CGFloat(n & 255) / 255, alpha: 1)
}
for width in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = width * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let transform = CGFloat(pixels) / 1024.0
        graphics.cgContext.scaleBy(x: transform, y: transform)
        let shell = NSBezierPath(roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840), xRadius: 195, yRadius: 195)
        NSGradient(starting: rgb(0x147b6b), ending: rgb(0x07383e))!.draw(in: shell, angle: 245)
        func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Int) {
            rgb(color).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: 24, yRadius: 24).fill()
        }
        bar(255, 253, 146, 518, 0xf0fff9)
        bar(255, 253, 516, 145, 0xf0fff9)
        bar(451, 442, 320, 139, 0x75ddbb)
        bar(451, 632, 139, 139, 0xb7efd8)
        bar(632, 632, 139, 139, 0xfbc46a)
        graphics.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(width)x\(width)" + (scale == 1 ? "" : "@2x") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(file))
    }
}
