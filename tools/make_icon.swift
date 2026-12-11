import AppKit

// Generuje AppIcon.iconset: ciemna konsoleta z kolorowymi padami i falą.
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let colors: [NSColor] = [
    NSColor(red: 0.93, green: 0.26, blue: 0.27, alpha: 1), NSColor(red: 0.98, green: 0.50, blue: 0.16, alpha: 1),
    NSColor(red: 0.16, green: 0.76, blue: 0.44, alpha: 1), NSColor(red: 0.16, green: 0.67, blue: 0.95, alpha: 1),
]
func draw(_ s: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s), pixelsHigh: Int(s), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.09
    let r = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bg = NSBezierPath(roundedRect: r, xRadius: s * 0.19, yRadius: s * 0.19)
    NSGradient(starting: NSColor(red: 0.13, green: 0.14, blue: 0.18, alpha: 1),
               ending: NSColor(red: 0.04, green: 0.045, blue: 0.06, alpha: 1))!.draw(in: bg, angle: -90)
    // pady 2x2
    let pad = r.width * 0.30, gap = r.width * 0.06
    let ox = r.minX + (r.width - 2 * pad - gap) / 2
    let oy = r.minY + r.height * 0.10
    for i in 0..<4 {
        let x = ox + CGFloat(i % 2) * (pad + gap), y = oy + CGFloat(i / 2) * (pad + gap)
        colors[i].setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: pad, height: pad), xRadius: pad * 0.18, yRadius: pad * 0.18).fill()
    }
    // fala
    let wave = NSBezierPath()
    let wy = r.minY + r.height * 0.86
    let n = 15
    for k in 0..<n {
        let x = r.minX + r.width * (0.14 + 0.72 * CGFloat(k) / CGFloat(n - 1))
        let h = r.height * 0.09 * CGFloat(abs(sin(Double(k) * 0.9)) * 0.8 + 0.2)
        wave.move(to: NSPoint(x: x, y: wy - h))
        wave.line(to: NSPoint(x: x, y: wy + h))
    }
    wave.lineWidth = max(1, s * 0.022)
    wave.lineCapStyle = .round
    NSColor(red: 0.2, green: 0.86, blue: 0.56, alpha: 1).setStroke()
    wave.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}
for (name, size) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                     ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = draw(CGFloat(size))
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
