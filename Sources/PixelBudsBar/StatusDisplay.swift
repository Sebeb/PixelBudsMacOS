import AppKit
import MaestroIOBluetooth

enum StatusBatteryMode: String, CaseIterable {
    case percentage, verticalBar, horizontalBar, hidden

    var label: String {
        switch self {
        case .percentage: return "Percentage"
        case .verticalBar: return "Vertical bar"
        case .horizontalBar: return "Horizontal bar"
        case .hidden: return "Hidden"
        }
    }
}

enum StatusDisplay {
    static let batteryKey = "pixelBudsBar.statusBattery"
    static let noiseKey = "pixelBudsBar.statusNoiseSymbols"

    static let lowBatteryRedKey = "pixelBudsBar.statusLowBatteryRed"
    static let hideDisconnectedKey = "pixelBudsBar.hideDisconnected"
    static let defaultBatteryMode: StatusBatteryMode = .verticalBar

    static func shouldHide(enabled: Bool, connection: BudsViewModel.ConnectionState) -> Bool {
        guard enabled else { return false }
        switch connection {
        case .idle, .error: return true
        case .connecting, .connected: return false
        }
    }

    static func warns(level: Int32, enabled: Bool) -> Bool { enabled && level < 15 }

    static func horizontalBarRect(at x: CGFloat) -> NSRect {
        NSRect(x: x + 2, y: 0.5, width: 14, height: 3)
    }

    struct Component: Equatable {
        let label: String
        let assetName: String
        let level: Int32
        var isAvailable = true
    }

    // Battery state is the available presence signal. Placement alone cannot
    // establish component connectivity, and zero is a valid reported level.
    static func components(left: Int32?, leftKnown: Bool, right: Int32?, rightKnown: Bool,
                           caseLevel: Int32?, caseKnown: Bool, model: BudsConnection.Model = .unknown,
                           leftAvailable: Bool = true, rightAvailable: Bool = true, caseAvailable: Bool = true) -> [Component] {
        var result: [Component] = []
        if leftKnown, let left { result.append(Component(label: "Left", assetName: model == .gen1 ? "PixelBudGen1Left" : "PixelBudLeft", level: left, isAvailable: leftAvailable)) }
        if caseKnown, let caseLevel { result.append(Component(label: "Case", assetName: "PixelBudsCase", level: caseLevel, isAvailable: caseAvailable)) }
        if rightKnown, let right { result.append(Component(label: "Right", assetName: model == .gen1 ? "PixelBudGen1Right" : "PixelBudRight", level: right, isAvailable: rightAvailable)) }
        return result
    }

    private static let componentImages: [String: NSImage] = {
        var images: [String: NSImage] = [:]
        for name in ["PixelBudLeft", "PixelBudsCase", "PixelBudRight", "PixelBudGen1Left", "PixelBudGen1Right"] {
            let url = Bundle.main.url(forResource: name, withExtension: "svg")
                ?? Bundle.module.url(forResource: name, withExtension: "svg")!
            let image = NSImage(contentsOf: url)!
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            images[name] = image
        }
        return images
    }()

    static func componentImage(named name: String) -> NSImage? { componentImages[name] }

    static func image(components: [Component], mode: StatusBatteryMode,
                      noiseState: MaestroPw_AncState?, showNoiseIcon: Bool, lowBatteryRed: Bool = true,
                      noiseIsCurrent: Bool = true) -> NSImage {
        let noiseIcon = showNoiseIcon ? NoiseControlIcon.image(for: noiseState) : nil
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        let batteryWidths = components.map { component -> CGFloat in
            switch mode {
            case .percentage: return ("\(component.level)%" as NSString).size(withAttributes: attributes).width + 3
            case .verticalBar: return 9
            case .horizontalBar: return 0
            case .hidden: return 0
            }
        }
        let width = components.isEmpty ? 18 : zip(components, batteryWidths).reduce(CGFloat(0)) { $0 + 19 + $1.1 }
        let size = NSSize(width: width + (noiseIcon == nil ? 0 : 19), height: 18)
        let colored = components.contains { $0.isAvailable && warns(level: $0.level, enabled: lowBatteryRed) }
        let image = NSImage(size: size, flipped: false) { _ in
            func drawGlyph(_ glyph: NSImage, at x: CGFloat, warning: Bool = false, aboveBar: Bool = false,
                           opacity: CGFloat = 1) {
                let fitted = glyph.size
                let scale = min(17 / fitted.width, (aboveBar ? 13 : 16) / fitted.height)
                let rect = NSRect(x: x + (18 - fitted.width * scale) / 2,
                                  y: aboveBar ? 4 + (14 - fitted.height * scale) / 2 : (18 - fitted.height * scale) / 2,
                                  width: fitted.width * scale, height: fitted.height * scale)
                // Explicit tint is required once a single red glyph makes the composite non-template.
                let tinted = NSImage(size: glyph.size)
                tinted.lockFocus()
                glyph.draw(in: NSRect(origin: .zero, size: glyph.size))
                (warning ? NSColor.systemRed : NSColor.labelColor).setFill()
                NSRect(origin: .zero, size: glyph.size).fill(using: .sourceIn)
                tinted.unlockFocus()
                tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: opacity)
            }
            func symbol(_ name: String, at x: CGFloat) {
                drawGlyph(NSImage(systemSymbolName: name, accessibilityDescription: nil)!, at: x)
            }
            var x: CGFloat = 0
            if components.isEmpty {
                symbol("headphones", at: x)
                x += 18
            }
            for (index, component) in components.enumerated() {
                let context = NSGraphicsContext.current!.cgContext
                context.saveGState()
                context.setAlpha(component.isAvailable ? 1 : 0.35)
                drawGlyph(componentImage(named: component.assetName)!, at: x,
                          warning: component.isAvailable && warns(level: component.level, enabled: lowBatteryRed),
                          aboveBar: mode == .horizontalBar, opacity: component.isAvailable ? 1 : 0.35)
                x += 18
                switch mode {
                case .percentage:
                    ("\(component.level)%" as NSString).draw(at: NSPoint(x: x + 2, y: 2), withAttributes: attributes)
                case .verticalBar, .horizontalBar:
                    let vertical = mode == .verticalBar
                    let rect = vertical ? NSRect(x: x + 2, y: 2, width: 5, height: 14) : horizontalBarRect(at: x - 18)
                    NSColor.labelColor.setStroke()
                    let outline = NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5)
                    outline.lineWidth = 1
                    outline.stroke()
                    var fill = rect.insetBy(dx: vertical ? 1.5 : 1, dy: vertical ? 1.5 : 1)
                    let fraction = CGFloat(min(100, max(0, component.level))) / 100
                    if vertical { fill.size.height *= fraction } else { fill.size.width *= fraction }
                    NSColor.labelColor.setFill()
                    fill.fill()
                case .hidden: break
                }
                x += batteryWidths[index] + 1
                context.restoreGState()
            }
            if let noiseIcon {
                let context = NSGraphicsContext.current!.cgContext
                context.saveGState()
                context.setAlpha(noiseIsCurrent ? 1 : 0.35)
                drawGlyph(noiseIcon, at: x + 1, opacity: noiseIsCurrent ? 1 : 0.35)
                context.restoreGState()
            }
            return true
        }
        image.isTemplate = !colored
        image.cacheMode = .never
        return image
    }
}
