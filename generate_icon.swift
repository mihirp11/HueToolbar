import AppKit

// Renders the menu-bar lightbulb into a macOS app icon (.iconset PNGs).
// Usage: swift generate_icon.swift <output-iconset-dir>

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let bulbColor = NSColor(calibratedRed: 1.0, green: 0.82, blue: 0.25, alpha: 1.0)   // warm yellow
let bgTop = NSColor(calibratedRed: 0.20, green: 0.20, blue: 0.23, alpha: 1.0)
let bgBottom = NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.11, alpha: 1.0)

/// A tinted bitmap of the SF Symbol at roughly `px` points.
func tintedBulb(px: CGFloat) -> NSBitmapImageRep {
    let cfg = NSImage.SymbolConfiguration(pointSize: px, weight: .regular)
    let symbol = NSImage(systemSymbolName: "lightbulb.fill", accessibilityDescription: nil)!
        .withSymbolConfiguration(cfg)!
    let size = symbol.size
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width.rounded()), pixelsHigh: Int(size.height.rounded()),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(origin: .zero, size: size)
    symbol.draw(in: rect)
    bulbColor.set()
    rect.fill(using: .sourceAtop)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func renderIcon(px: Int) -> Data {
    let size = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Rounded-square background with the standard macOS corner ratio.
    let inset = size * 0.05
    let bgRect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = bgRect.width * 0.2237
    let path = NSBezierPath(roundedRect: bgRect, xRadius: radius, yRadius: radius)
    NSGradient(starting: bgBottom, ending: bgTop)!.draw(in: path, angle: 90)

    // Soft glow behind the bulb.
    let glow = NSBezierPath(ovalIn: NSRect(x: size * 0.28, y: size * 0.30, width: size * 0.44, height: size * 0.44))
    bulbColor.withAlphaComponent(0.18).setFill()
    glow.fill()

    // Centered bulb.
    let bulb = tintedBulb(px: size * 0.62)
    let bw = CGFloat(bulb.pixelsWide), bh = CGFloat(bulb.pixelsHigh)
    let scale = (size * 0.55) / max(bw, bh)
    let drawW = bw * scale, drawH = bh * scale
    bulb.draw(in: NSRect(x: (size - drawW) / 2, y: (size - drawH) / 2, width: drawW, height: drawH),
              from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let entries: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

for entry in entries {
    let data = renderIcon(px: entry.px)
    try! data.write(to: URL(fileURLWithPath: "\(outDir)/\(entry.name)"))
    print("✓ \(entry.name) (\(entry.px)px)")
}
print("Done → \(outDir)")
