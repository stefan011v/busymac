// Draws the app icon and writes an .iconset folder. Usage: make-icon <output.iconset>
import AppKit

func drawIcon(size: CGFloat) -> NSBitmapImageRep {
    let px = Int(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = size / 1024

    // Background squircle on the standard macOS icon grid (824 pt inside 1024)
    let bg = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: bg, xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.13, blue: 0.32, alpha: 1),
                        NSColor(srgbRed: 0.07, green: 0.45, blue: 0.55, alpha: 1)])!
        .draw(in: shape, angle: 90)

    let center = NSPoint(x: 512 * s, y: 450 * s)
    let radius = 260 * s
    let width = 64 * s

    func arc(from: CGFloat, to: CGFloat, color: NSColor) {
        let p = NSBezierPath()
        p.appendArc(withCenter: center, radius: radius, startAngle: from, endAngle: to, clockwise: true)
        p.lineWidth = width
        p.lineCapStyle = .round
        color.setStroke()
        p.stroke()
    }
    // Track, then green / yellow / red value segments
    arc(from: 210, to: -30, color: NSColor.white.withAlphaComponent(0.18))
    arc(from: 210, to: 130, color: NSColor(srgbRed: 0.30, green: 0.85, blue: 0.50, alpha: 1))
    arc(from: 122, to: 62, color: NSColor(srgbRed: 1.00, green: 0.80, blue: 0.25, alpha: 1))
    arc(from: 54, to: 20, color: NSColor(srgbRed: 1.00, green: 0.38, blue: 0.32, alpha: 1))

    // Needle
    let angle = 75 * CGFloat.pi / 180
    let tip = NSPoint(x: center.x + cos(angle) * (radius - 70 * s), y: center.y + sin(angle) * (radius - 70 * s))
    let needle = NSBezierPath()
    needle.move(to: center)
    needle.line(to: tip)
    needle.lineWidth = 30 * s
    needle.lineCapStyle = .round
    NSColor.white.setStroke()
    needle.stroke()
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x - 44 * s, y: center.y - 44 * s, width: 88 * s, height: 88 * s)).fill()

    // Three small usage bars at the bottom
    for (i, h) in [70.0, 110.0, 50.0].enumerated() {
        let x = (392 + CGFloat(i) * 92) * s
        let bar = NSBezierPath(roundedRect: NSRect(x: x, y: 190 * s, width: 56 * s, height: CGFloat(h) * s),
                               xRadius: 14 * s, yRadius: 14 * s)
        NSColor.white.withAlphaComponent(0.85).setFill()
        bar.fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let rep = drawIcon(size: CGFloat(base * scale))
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name)"))
    }
}
