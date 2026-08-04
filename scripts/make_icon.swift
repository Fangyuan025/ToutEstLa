// Generate the app icon: orange rounded square + white magnifier (a nod to
// Everything's orange)
// Usage: swift make_icon.swift <output directory>
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func drawIcon(size: Int) -> NSImage {
    let s = CGFloat(size)
    let img = NSImage(size: NSSize(width: s, height: s))
    img.lockFocus()

    let inset = s * 0.05
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = s * 0.2
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    let gradient = NSGradient(starting: NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.15, alpha: 1),
                              ending: NSColor(calibratedRed: 0.93, green: 0.42, blue: 0.05, alpha: 1))!
    gradient.draw(in: path, angle: -90)

    // Magnifier
    NSColor.white.setStroke()
    let lw = s * 0.075
    let circle = NSBezierPath(ovalIn: NSRect(x: s * 0.26, y: s * 0.36, width: s * 0.38, height: s * 0.38))
    circle.lineWidth = lw
    circle.stroke()
    let handle = NSBezierPath()
    handle.move(to: NSPoint(x: s * 0.60, y: s * 0.40))
    handle.line(to: NSPoint(x: s * 0.74, y: s * 0.26))
    handle.lineWidth = lw
    handle.lineCapStyle = .round
    handle.stroke()

    img.unlockFocus()
    return img
}

func savePNG(_ img: NSImage, to path: String, pixels: Int) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    img.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

for (name, px) in [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
                   ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256),
                   ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024)] {
    savePNG(drawIcon(size: px), to: "\(outDir)/\(name).png", pixels: px)
}
print("iconset generated: \(outDir)")
