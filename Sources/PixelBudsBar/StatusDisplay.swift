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

    struct Component: Equatable {
        let label: String
        let assetName: String
        let level: Int32
    }

    // Battery state is the available presence signal. Placement alone cannot
    // establish component connectivity, and zero is a valid reported level.
    static func components(left: Int32?, leftKnown: Bool, right: Int32?, rightKnown: Bool,
                           caseLevel: Int32?, caseKnown: Bool) -> [Component] {
        var result: [Component] = []
        if leftKnown, let left { result.append(Component(label: "Left", assetName: "PixelBudLeft", level: left)) }
        if caseKnown, let caseLevel { result.append(Component(label: "Case", assetName: "PixelBudsCase", level: caseLevel)) }
        if rightKnown, let right { result.append(Component(label: "Right", assetName: "PixelBudRight", level: right)) }
        return result
    }

    private static let componentImages: [String: NSImage] = {
        var images: [String: NSImage] = [:]
        for name in ["PixelBudLeft", "PixelBudsCase", "PixelBudRight"] {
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

    static func noiseSymbol(_ state: MaestroPw_AncState?) -> String? {
        switch state {
        case .active: return "waveform.slash"
        case .aware: return "waveform"
        case .adaptive: return "waveform.badge.magnifyingglass"
        case .off: return "speaker.slash"
        default: return nil
        }
    }

    static func image(components: [Component], mode: StatusBatteryMode,
                      noiseSymbol: String?, dot: NSColor?) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        let batteryWidths = components.map { component -> CGFloat in
            switch mode {
            case .percentage: return ("\(component.level)%" as NSString).size(withAttributes: attributes).width + 3
            case .verticalBar: return 9
            case .horizontalBar: return 23
            case .hidden: return 0
            }
        }
        let width = components.isEmpty ? 18 : zip(components, batteryWidths).reduce(CGFloat(0)) { $0 + 19 + $1.1 }
        let size = NSSize(width: width + (noiseSymbol == nil && dot == nil ? 0 : 19), height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            func drawGlyph(_ glyph: NSImage, at x: CGFloat) {
                let fitted = glyph.size
                let scale = min(17 / fitted.width, 16 / fitted.height)
                let rect = NSRect(x: x + (18 - fitted.width * scale) / 2,
                                  y: (18 - fitted.height * scale) / 2,
                                  width: fitted.width * scale, height: fitted.height * scale)
                // Colored dots require a non-template composite, so explicitly
                // tint the symbol alpha without recoloring adjacent content.
                let context = NSGraphicsContext.current!.cgContext
                context.saveGState()
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                glyph.draw(in: rect)
                NSColor.labelColor.setFill()
                rect.fill(using: .sourceIn)
                context.endTransparencyLayer()
                context.restoreGState()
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
                drawGlyph(componentImage(named: component.assetName)!, at: x)
                x += 18
                switch mode {
                case .percentage:
                    ("\(component.level)%" as NSString).draw(at: NSPoint(x: x + 2, y: 2), withAttributes: attributes)
                case .verticalBar, .horizontalBar:
                    let vertical = mode == .verticalBar
                    let rect = NSRect(x: x + 2, y: vertical ? 2 : 5,
                                      width: vertical ? 5 : 19, height: vertical ? 14 : 8)
                    NSColor.labelColor.setStroke()
                    let outline = NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5)
                    outline.lineWidth = 1
                    outline.stroke()
                    var fill = rect.insetBy(dx: 1.5, dy: 1.5)
                    let fraction = CGFloat(min(100, max(0, component.level))) / 100
                    if vertical { fill.size.height *= fraction } else { fill.size.width *= fraction }
                    NSColor.labelColor.setFill()
                    fill.fill()
                case .hidden: break
                }
                x += batteryWidths[index] + 1
            }
            if let noiseSymbol { symbol(noiseSymbol, at: x + 1) }
            if let dot {
                dot.setFill()
                NSBezierPath(ovalIn: NSRect(x: x + 5, y: 5, width: 8, height: 8)).fill()
            }
            return true
        }
        image.isTemplate = dot == nil
        image.cacheMode = .never
        return image
    }
}
