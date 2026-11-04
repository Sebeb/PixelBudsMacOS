import AppKit
import HeadphoneCore

/// Shared templates keep menu-bar and popover mode identities identical.
enum NoiseControlIcon {
    static func assetName(for state: NoiseMode?) -> String? {
        switch state?.category {
        case "cancellation": return "NoiseCancellation"
        case "off": return "NoiseOff"
        case "transparency": return "NoiseTransparency"
        case "adaptive": return "NoiseAdaptive"
        default: return nil
        }
    }

    private static let images: [String: NSImage] = {
        var result: [String: NSImage] = [:]
        for state: NoiseMode in [.off, .active, .aware, .adaptive] {
            let name = assetName(for: state)!
            let url = Bundle.main.url(forResource: name, withExtension: "svg")
                ?? Bundle.module.url(forResource: name, withExtension: "svg")!
            result[name] = load(from: url)
        }
        return result
    }()

    static func load(from url: URL) -> NSImage {
        let image = NSImage(contentsOf: url)!
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }

    static func image(for state: NoiseMode?) -> NSImage? {
        assetName(for: state).flatMap { images[$0] }
    }
}
