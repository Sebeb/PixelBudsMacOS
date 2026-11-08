#!/usr/bin/env swift
import AppKit

// Native light/dark sheets show popup image order alongside native-size symbols.
let args = CommandLine.arguments
guard args.count == 3 else { fatalError("Usage: swift Scripts/render-component-artwork.swift provider-resources output-directory") }
let resources = URL(fileURLWithPath: args[1])
let output = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: resources.appendingPathComponent("Artwork/ComponentSources.json"))) as! [[String: Any]]
for page in stride(from: 0, to: rows.count, by: 8) {
    let models = rows[page..<min(page + 8, rows.count)].map { $0["model"] as! String }
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: models.count * 180,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    for (index, model) in models.enumerated() {
        let y = CGFloat(models.count - index - 1) * 180
        for dark in [false, true] {
            let x: CGFloat = dark ? 600 : 0
            let foreground: NSColor = dark ? .white : .black
            (dark ? NSColor(calibratedWhite: 0.14, alpha: 1) : NSColor(calibratedWhite: 0.96, alpha: 1)).setFill()
            NSRect(x: x, y: y, width: 600, height: 180).fill()
            (model as NSString).draw(at: NSPoint(x: x + 10, y: y + 158), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: foreground])
            for (column, role) in ["Right", "Case", "Left"].enumerated() {
                let photo = NSImage(contentsOf: resources.appendingPathComponent("Artwork/\(model)-\(role)-Product.png"))!
                photo.draw(in: NSRect(x: x + 5 + CGFloat(column) * 108, y: y + 35, width: 108, height: 108))
            }
            for (column, role) in ["Left", "Right", "Case"].enumerated() {
                let icon = NSImage(contentsOf: resources.appendingPathComponent("Artwork/\(model)-\(role).svg"))!
                let mask = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 144, pixelsHigh: 144,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: mask)
                let rect = NSRect(x: 0, y: 0, width: 144, height: 144)
                icon.draw(in: rect)
                foreground.setFill(); rect.fill(using: .sourceIn)
                NSGraphicsContext.restoreGraphicsState()
                let tinted = NSImage(size: NSSize(width: 144, height: 144)); tinted.addRepresentation(mask)
                let position = x + 340 + CGFloat(column) * 84
                tinted.draw(in: NSRect(x: position, y: y + 65, width: 60, height: 60))
                tinted.draw(in: NSRect(x: position + 21, y: y + 30, width: 18, height: 18))
            }
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("components-\(page / 8 + 1).png"))
}
