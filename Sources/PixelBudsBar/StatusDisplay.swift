import AppKit
import HeadphoneCore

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

enum StatusAutohideMode: String, CaseIterable {
    case batteryIndicators, batteryAndDeviceIcons, off

    var explanation: String {
        switch self {
        case .batteryIndicators:
            return "Hides battery indicators 30 seconds after connecting, except when a battery is low."
        case .batteryAndDeviceIcons:
            return "Hides battery indicators and device icons 30 seconds after connecting, except when a battery is low."
        case .off:
            return "Nothing hides automatically."
        }
    }

    var label: String {
        switch self {
        case .batteryIndicators: return "Battery indicators"
        case .batteryAndDeviceIcons: return "Battery + device icons"
        case .off: return "Off"
        }
    }
}

enum StatusDisplay {
    static let batteryKey = "pixelBudsBar.statusBattery"
    static let noiseKey = "pixelBudsBar.statusNoiseSymbols"

    static let autohideBatteryKey = "pixelBudsBar.statusAutohideBattery"
    static let autohideKey = "pixelBudsBar.statusAutohide"

    static func migrateAutohide(in defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: autohideKey) == nil else { return }
        let mode: StatusAutohideMode = defaults.bool(forKey: autohideBatteryKey) ? .batteryIndicators : .off
        defaults.set(mode.rawValue, forKey: autohideKey)
    }

    static let imageHeight: CGFloat = 22
    static let iconWidth: CGFloat = 22
    static let noiseWidth: CGFloat = 24
    static let hideDisconnectedKey = "pixelBudsBar.hideDisconnected"
    static let defaultBatteryMode: StatusBatteryMode = .verticalBar

    static func shouldHide(enabled: Bool, connection: BudsViewModel.ConnectionState,
                           nativeConnected: Bool = false) -> Bool {
        guard enabled, !nativeConnected else { return false }
        switch connection {
        case .idle, .error: return true
        case .connecting, .connected: return false
        }
    }

    static func warns(level: Int32) -> Bool { level < 15 }

    // Keep depleted batteries visible without changing their reported percentage.
    static func batteryFillFraction(level: Int32) -> CGFloat {
        CGFloat(min(100, max(15, level))) / 100
    }

    static func horizontalBarRect(at x: CGFloat) -> NSRect {
        NSRect(x: x + 2, y: 0.5, width: 18, height: 3)
    }

    struct Component: Equatable {
        let label: String
        let assetName: String
        let level: Int32
    }

    struct DeviceIcons {
        let left: String
        let caseUnit: String
        let right: String
    }

    static func deviceIcons(model: PresentationModel, artwork: DeviceArtwork? = nil) -> DeviceIcons {
        DeviceIcons(left: "Placeholder-Right", caseUnit: "Placeholder-Case", right: "Placeholder-Left")
    }

    // Battery state is the available presence signal. Placement alone cannot
    // establish component connectivity, and zero is a valid reported level.
    static func components(left: Int32?, leftKnown: Bool, right: Int32?, rightKnown: Bool,
                           caseLevel: Int32?, caseKnown: Bool, model: PresentationModel = .unknown,
                           artwork: DeviceArtwork? = nil,
                           leftAvailable: Bool = true, rightAvailable: Bool = true, caseAvailable: Bool = true) -> [Component] {
        var result: [Component] = []
        let icons = deviceIcons(model: model, artwork: artwork)
        if leftKnown, leftAvailable, let left { result.append(Component(label: "Left", assetName: icons.left, level: left)) }
        if caseKnown, caseAvailable, let caseLevel { result.append(Component(label: "Case", assetName: icons.caseUnit, level: caseLevel)) }
        if rightKnown, rightAvailable, let right { result.append(Component(label: "Right", assetName: icons.right, level: right)) }
        return result
    }

    static func components(snapshot: DeviceSnapshot, resourcesURL: URL?, variant: ArtworkVariant? = nil) -> [Component] {
        snapshot.profile.components.compactMap { descriptor in
            guard let state = snapshot.components.first(where: { $0.id == descriptor.id }),
                  let percent = state.batteryPercent else { return nil }
            let reference = variant?.components.first { $0.id == descriptor.id }?.menuBarArtwork ?? descriptor.menuBarArtwork
            let path = reference.flatMap { resourcesURL?.appendingPathComponent($0.path).path }
            return Component(label: descriptor.name, assetName: path ?? "Placeholder-Right", level: Int32(percent))
        }
    }

    private static let componentImages: [String: NSImage] = {
        var images: [String: NSImage] = [:]
        for name in ["Placeholder-Left", "Placeholder-Right", "Placeholder-Case"] {
            let url = Bundle.main.url(forResource: name, withExtension: "svg")
                ?? Bundle.module.url(forResource: name, withExtension: "svg")!
            let image = NSImage(contentsOf: url)!
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            images[name] = image
        }
        return images
    }()

    static func componentImage(named name: String) -> NSImage? {
        if name.hasPrefix("/"), let image = NSImage(contentsOfFile: name) {
            image.size = NSSize(width: 18, height: 18); image.isTemplate = true
            return image
        }
        return componentImages[name] ?? componentImages["Placeholder-Right"]
    }

    static func noiseIsDimmed(snapshot: BudsViewModel.BudsSnapshot?) -> Bool {
        guard let snapshot, !snapshot.bothInCase else { return true }
        // Head events are disabled because that subscription freezes other streams.
        // Use live noise-mode availability rather than the unpopulated in-ear fields.
        return NoiseControlIcon.assetName(for: snapshot.anc) == nil
    }

    static func image(components: [Component], mode: StatusBatteryMode,
                      noiseState: NoiseMode?, showNoiseIcon: Bool,
                      noiseIsCurrent: Bool = true, showDeviceIcons: Bool = true,
                      noiseIsDimmed: Bool = false, permissionRequired: Bool = false) -> NSImage {
        let showDeviceIcons = showDeviceIcons || permissionRequired
        let noiseIcon = showNoiseIcon && noiseIsCurrent ? NoiseControlIcon.image(for: noiseState) : nil
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        let visibleComponents = showDeviceIcons ? components : []
        let batteryWidths = visibleComponents.map { component -> CGFloat in
            switch mode {
            case .percentage: return ("\(component.level)%" as NSString).size(withAttributes: attributes).width + 3
            case .verticalBar: return 9
            case .horizontalBar: return 0
            case .hidden: return 0
            }
        }
        let width = !showDeviceIcons ? 0 : components.isEmpty ? iconWidth : zip(components, batteryWidths).reduce(CGFloat(0)) { $0 + iconWidth + 2 + $1.1 }
        let size = NSSize(width: width + (noiseIcon == nil ? 0 : noiseWidth), height: imageHeight)
        let colored = permissionRequired || visibleComponents.contains { warns(level: $0.level) }
        let image = NSImage(size: size, flipped: false) { _ in
            func drawGlyph(_ glyph: NSImage, at x: CGFloat, warning: Bool = false, aboveBar: Bool = false,
                           opacity: CGFloat = 1) {
                let fitted = glyph.size
                let scale = min(21 / fitted.width, (aboveBar ? 17 : 20) / fitted.height)
                let rect = NSRect(x: x + (iconWidth - fitted.width * scale) / 2,
                                  y: aboveBar ? 4.5 + (17 - fitted.height * scale) / 2 : (imageHeight - fitted.height * scale) / 2,
                                  width: fitted.width * scale, height: fitted.height * scale)
                // Tint in the destination context so enlarged SVGs remain sharp.
                let context = NSGraphicsContext.current!.cgContext
                context.saveGState()
                context.setAlpha(opacity)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                glyph.draw(in: rect)
                (warning ? NSColor.systemRed : NSColor.labelColor).setFill()
                rect.fill(using: .sourceIn)
                context.endTransparencyLayer()
                context.restoreGState()
            }
            var x: CGFloat = 0
            if let noiseIcon {
                drawGlyph(noiseIcon, at: x, opacity: noiseIsDimmed ? 0.35 : 1)
                x += noiseWidth
            }
            if showDeviceIcons && components.isEmpty {
                drawGlyph(componentImage(named: "Placeholder-Case")!, at: x)
            }
            for (index, component) in visibleComponents.enumerated() {
                drawGlyph(componentImage(named: component.assetName)!, at: x,
                          warning: mode == .hidden && warns(level: component.level),
                          aboveBar: mode == .horizontalBar)
                x += iconWidth
                let batteryColor = warns(level: component.level) ? NSColor.systemRed : NSColor.labelColor
                switch mode {
                case .percentage:
                    var textAttributes = attributes
                    textAttributes[.foregroundColor] = batteryColor
                    ("\(component.level)%" as NSString).draw(at: NSPoint(x: x + 2, y: 3), withAttributes: textAttributes)
                case .verticalBar, .horizontalBar:
                    let vertical = mode == .verticalBar
                    let rect = vertical ? NSRect(x: x + 2, y: 3, width: 5, height: 16) : horizontalBarRect(at: x - iconWidth)
                    NSColor.labelColor.setStroke()
                    let outline = NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5)
                    outline.lineWidth = 1
                    outline.stroke()
                    var fill = rect.insetBy(dx: vertical ? 1.5 : 1, dy: vertical ? 1.5 : 1)
                    let fraction = batteryFillFraction(level: component.level)
                    if vertical { fill.size.height *= fraction } else { fill.size.width *= fraction }
                    batteryColor.setFill()
                    fill.fill()
                case .hidden: break
                }
                x += batteryWidths[index] + 2
            }
            if permissionRequired {
                let badge = NSBezierPath(ovalIn: NSRect(x: size.width - 7, y: imageHeight - 7, width: 6, height: 6))
                NSColor.windowBackgroundColor.setStroke()
                badge.lineWidth = 1.5
                badge.stroke()
                NSColor.systemRed.setFill()
                badge.fill()
            }
            return true
        }
        image.isTemplate = !colored
        return image
    }
}
