import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let artwork = URL(fileURLWithPath: "Resources/Clawd/clawd-happy.svg")
guard let clawd = NSImage(contentsOf: artwork) else { fatalError("Missing Clawd artwork") }
for scale in [1, 2] {
    let size = NSSize(width: 600, height: 324)
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600 * scale, pixelsHigh: 324 * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor(srgbRed: 0.977, green: 0.972, blue: 0.957, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    let font = NSFont(name: "Georgia", size: 34) ?? NSFont.systemFont(ofSize: 34, weight: .medium)
    let title = NSAttributedString(string: "Plaude", attributes: [.font: font, .kern: -1.3,
        .foregroundColor: NSColor(srgbRed: 0.15, green: 0.14, blue: 0.12, alpha: 1)])
    let start = (size.width - title.size().width - 54) / 2
    clawd.draw(in: NSRect(x: start - 42, y: 230, width: 132, height: 132))
    title.draw(at: NSPoint(x: start + 54, y: 239))
    let arrow = NSBezierPath()
    arrow.lineWidth = 3
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: 255, y: 141))
    arrow.curve(to: NSPoint(x: 345, y: 143), controlPoint1: NSPoint(x: 278, y: 153),
                controlPoint2: NSPoint(x: 316, y: 154))
    arrow.move(to: NSPoint(x: 333, y: 160))
    arrow.line(to: NSPoint(x: 346, y: 143))
    arrow.line(to: NSPoint(x: 326, y: 134))
    NSColor(srgbRed: 0.78, green: 0.38, blue: 0.24, alpha: 1).setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let image = output.appendingPathComponent(scale == 1 ? "install.png" : "install@2x.png")
    try bitmap.representation(using: .png, properties: [:])!.write(to: image)
}
