import AppKit
import Foundation

// A native resource fixture, independent of app lifecycle and Bluetooth access.
let arguments = CommandLine.arguments
let root = URL(fileURLWithPath: arguments[1])
let output = URL(fileURLWithPath: arguments[2])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let sources = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Artwork/Sources.json"))) as! [[String: Any]]
for page in stride(from: 0, to: sources.count, by: 10) {
    let rows = Array(sources[page..<min(page + 10, sources.count)])
    let size = NSSize(width: 1200, height: rows.count * 150)
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    for (index, row) in rows.enumerated() {
        let y = CGFloat(rows.count - index - 1) * 150
        let model = row["model"] as! String
        for dark in [false, true] {
            let x: CGFloat = dark ? 600 : 0
            (dark ? NSColor(calibratedWhite: 0.12, alpha: 1) : NSColor(calibratedWhite: 0.96, alpha: 1)).setFill()
            NSRect(x: x, y: y, width: 600, height: 150).fill()
            let foreground: NSColor = dark ? .white : .black
            (model as NSString).draw(at: NSPoint(x: x + 10, y: y + 125), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: foreground])
            if !dark {
                for tileY in 0..<12 {
                    for tileX in 0..<19 {
                        NSColor(calibratedWhite: (tileX + tileY) % 2 == 0 ? 0.88 : 0.97, alpha: 1).setFill()
                        NSRect(x: x + 10 + CGFloat(tileX * 10), y: y + 5 + CGFloat(tileY * 9), width: 10, height: 9).fill()
                    }
                }
            }
            let photo = NSImage(contentsOf: root.appendingPathComponent(row["resource"] as! String))!
            let scale = min(190 / photo.size.width, 115 / photo.size.height)
            let photoSize = NSSize(width: photo.size.width * scale, height: photo.size.height * scale)
            photo.draw(in: NSRect(x: x + 10 + (190 - photoSize.width) / 2, y: y + 5 + (115 - photoSize.height) / 2, width: photoSize.width, height: photoSize.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high])
            let roles = model.hasPrefix("WH-") ? ["Headset"] : ["Left", "Right", "Case"]
            for (roleIndex, role) in roles.enumerated() {
                let image = NSImage(contentsOf: root.appendingPathComponent("Artwork/\(model)-\(role).svg"))!
                let iconBitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 144, pixelsHigh: 144, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: iconBitmap)
                let iconRect = NSRect(x: 0, y: 0, width: 144, height: 144)
                image.draw(in: iconRect)
                foreground.setFill()
                iconRect.fill(using: .sourceIn)
                NSGraphicsContext.restoreGraphicsState()
                let mask = NSImage(size: NSSize(width: 144, height: 144))
                mask.addRepresentation(iconBitmap)
                let position = x + 220 + CGFloat(roleIndex) * 120
                mask.draw(in: NSRect(x: position, y: y + 37, width: 72, height: 72))
                mask.draw(in: NSRect(x: position + 77, y: y + 64, width: 18, height: 18))
            }
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("sony-\(page / 10 + 1).png"))
}
