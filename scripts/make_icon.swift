import AppKit
let out = CommandLine.arguments[1]
let S: CGFloat = 1024
let img = NSImage(size: NSSize(width: S, height: S), flipped: true) { _ in
    let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
    let bg = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(srgbRed: 0.16, green: 0.20, blue: 0.42, alpha: 1),
                        NSColor(srgbRed: 0.36, green: 0.22, blue: 0.62, alpha: 1)])!.draw(in: bg, angle: 90)
    func line(_ pts: [(CGFloat, CGFloat)], _ c: NSColor) {
        let p = NSBezierPath(); p.lineWidth = 34; p.lineCapStyle = .round; p.lineJoinStyle = .round
        p.move(to: NSPoint(x: pts[0].0, y: pts[0].1))
        for q in pts.dropFirst() { p.line(to: NSPoint(x: q.0, y: q.1)) }
        c.setStroke(); p.stroke()
    }
    let blue = NSColor(srgbRed: 0.35, green: 0.70, blue: 1.0, alpha: 1)
    let green = NSColor(srgbRed: 0.35, green: 0.90, blue: 0.50, alpha: 1)
    let orange = NSColor(srgbRed: 1.0, green: 0.65, blue: 0.25, alpha: 1)
    line([(400, 230), (400, 800)], blue)
    let p1 = NSBezierPath(); p1.lineWidth = 34; p1.lineCapStyle = .round
    p1.move(to: NSPoint(x: 400, y: 690)); p1.curve(to: NSPoint(x: 630, y: 480), controlPoint1: NSPoint(x: 400, y: 560), controlPoint2: NSPoint(x: 630, y: 600))
    p1.line(to: NSPoint(x: 630, y: 420)); p1.curve(to: NSPoint(x: 400, y: 300), controlPoint1: NSPoint(x: 630, y: 340), controlPoint2: NSPoint(x: 400, y: 380))
    green.setStroke(); p1.stroke()
    for (x, y, c) in [(400.0, 800.0, blue), (400, 560, blue), (630, 450, green), (400, 230, orange)] as [(CGFloat, CGFloat, NSColor)] {
        let r: CGFloat = 52
        let o = NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        NSColor.white.setFill(); o.fill()
        o.lineWidth = 26; c.setStroke(); o.stroke()
    }
    return true
}
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
img.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
