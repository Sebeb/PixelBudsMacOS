#!/usr/bin/env swift
import AppKit

// Keep Raycast's small search icons aligned with the app's graphite icon tile.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let output = root.appendingPathComponent("Raycast/assets")
let resources = root.appendingPathComponent("Sources/PixelBudsBar/Resources")
let size = NSSize(width: 512, height: 512)

func image(_ url: URL) -> NSImage {
    guard let image = NSImage(contentsOf: url) else { fatalError("Cannot load \(url.path)") }
    return image
}

func render(_ name: String, draw: () -> Void) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let tile = NSBezierPath(roundedRect: NSRect(x: 16, y: 16, width: 480, height: 480), xRadius: 108, yRadius: 108)
    NSGradient(starting: NSColor(srgbRed: 0.19, green: 0.21, blue: 0.24, alpha: 1),
               ending: NSColor(srgbRed: 0.035, green: 0.045, blue: 0.065, alpha: 1))!.draw(in: tile, angle: -90)
    NSColor.white.withAlphaComponent(0.22).setStroke()
    tile.lineWidth = 2
    tile.stroke()
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
}

for (name, glyph) in [("noise-cancellation", "NoiseCancellation"), ("transparency", "NoiseTransparency"),
                      ("off", "NoiseOff"), ("adaptive", "NoiseAdaptive")] {
    let glyph = image(resources.appendingPathComponent(glyph + ".svg"))
    try render(name) { glyph.draw(in: NSRect(x: 104, y: 104, width: 304, height: 304)) }
}

func symbol(_ name: String, in rect: NSRect) {
    let configuration = NSImage.SymbolConfiguration(pointSize: 160, weight: .medium)
        .applying(.init(paletteColors: [.white]))
    let glyph = NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(configuration)!
    let scale = min(rect.width / glyph.size.width, rect.height / glyph.size.height)
    let fitted = NSSize(width: glyph.size.width * scale, height: glyph.size.height * scale)
    glyph.draw(in: NSRect(x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2,
                         width: fitted.width, height: fitted.height))
}

for (name, glyph) in [("ring-left", "earbud.left"), ("ring-right", "earbud.right"), ("ring-both", "earbuds")] {
    try render(name) {
        symbol(glyph, in: NSRect(x: 136, y: 154, width: 240, height: 236))
        symbol("wave.3.right", in: NSRect(x: 222, y: 78, width: 68, height: 68))
    }
}
try render("stop-ringing") { symbol("bell.slash.fill", in: NSRect(x: 118, y: 118, width: 276, height: 276)) }
let caseImage = image(root.appendingPathComponent("Resources/PixelBudsBar/AppIcon.icon/Assets/Case.png"))
try render("icon") {
    caseImage.draw(in: NSRect(x: 0, y: 0, width: size.width, height: size.height))
}
