import AppKit
import Foundation

// AppKit decodes the same provider resources as the host, without starting it.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let artwork = root.appendingPathComponent("Resources/Artwork")
let output = root.appendingPathComponent("Documentation/Artwork")
let models = ["Buds", "BudsPlus", "BudsLive", "BudsPro", "Buds2", "Buds2Pro", "Buds3", "Buds3Pro", "Buds4", "Buds4Pro"]
let width = 1200
let height = 1800
for dark in [false, true] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let background = dark ? NSColor(calibratedWhite: 0.14, alpha: 1) : NSColor(calibratedWhite: 0.96, alpha: 1)
    let foreground = dark ? NSColor.white : NSColor.black
    background.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 13) {
        (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: foreground])
    }
    for (index, model) in models.enumerated() {
        let x = CGFloat(index % 2) * 600
        let y = CGFloat(height - (index / 2 + 1) * 360)
        label(model, x + 18, y + 328, 16)
        let photo = NSImage(contentsOf: artwork.appendingPathComponent(model + "-Product.png"))!
        photo.draw(in: NSRect(x: x + 15, y: y + 75, width: 280, height: 210))
        for (column, role) in ["Left", "Right", "Case"].enumerated() {
            let icon = NSImage(contentsOf: artwork.appendingPathComponent(model + "-" + role + ".svg"))!
            // Render a template mask at exactly 18 pixels, then tint that mask.
            let tile = NSImage(size: NSSize(width: 18, height: 18))
            tile.lockFocus()
            icon.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
            foreground.setFill()
            NSRect(x: 0, y: 0, width: 18, height: 18).fill(using: .sourceIn)
            tile.unlockFocus()
            let iconX = x + 325 + CGFloat(column) * 90
            tile.draw(in: NSRect(x: iconX + 18, y: y + 245, width: 18, height: 18))
            context.imageInterpolation = .none
            tile.draw(in: NSRect(x: iconX, y: y + 155, width: 54, height: 54))
            context.imageInterpolation = .high
            label(role, iconX + 8, y + 125)
        }
        label("18 px above; 3x inspection below", x + 320, y + 75, 11)
    }
    NSGraphicsContext.restoreGraphicsState()
    let name = dark ? "contact-sheet-dark.png" : "contact-sheet-light.png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
    print(output.appendingPathComponent(name).path)
}
