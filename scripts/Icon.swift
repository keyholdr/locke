import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(size) / 1024)
        transform.concat()
        let shape = NSBezierPath(roundedRect: NSRect(x: 93, y: 93, width: 838, height: 838), xRadius: 194, yRadius: 194)
        NSGradient(starting: NSColor(srgbRed: 0.83, green: 0.43, blue: 0.29, alpha: 1),
                   ending: NSColor(srgbRed: 0.56, green: 0.21, blue: 0.11, alpha: 1))!.draw(in: shape, angle: -78)
        NSColor(srgbRed: 1,green: 0.96,blue: 0.88,alpha: 1).setStroke()
        let logo = NSBezierPath()
        logo.lineWidth = 49
        logo.lineJoinStyle = .round
        logo.lineCapStyle = .round
        logo.move(to: NSPoint(x: 279, y: 337))
        logo.line(to: NSPoint(x: 279, y: 699))
        logo.line(to: NSPoint(x: 432, y: 763))
        logo.line(to: NSPoint(x: 432, y: 401))
        logo.close()
        logo.move(to: NSPoint(x: 432, y: 401))
        logo.line(to: NSPoint(x: 585, y: 465))
        logo.line(to: NSPoint(x: 585, y: 713))
        logo.move(to: NSPoint(x: 355, y: 263))
        logo.line(to: NSPoint(x: 742, y: 425))
        logo.line(to: NSPoint(x: 742, y: 615))
        logo.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using: .png, properties: [:])!.write(
            to: folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}
