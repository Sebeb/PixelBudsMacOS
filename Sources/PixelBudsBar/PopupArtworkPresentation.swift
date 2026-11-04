import AppKit
import HeadphoneCore
import ExtensionRuntime

extension PopupPresentation {
    private var artworkSnapshot: DeviceSnapshot? {
        (connected ? snapshot?.neutral : nil) ?? retained?.neutral
    }

    /// A complete product render appears once when the provider has no component photographs.
    var productImage: NSImage? {
        guard let profile = artworkSnapshot?.profile,
              profile.components.allSatisfy({ component in
                  artwork?.variant.components.first { $0.id == component.id }?.popupArtwork == nil
                      && component.popupArtwork == nil
              }) else { return nil }
        return loadArtwork(artwork?.variant.popupArtwork ?? profile.popupArtwork)
    }

    func componentStatusImage(id: String) -> NSImage? {
        let reference = artwork?.variant.components.first { $0.id == id }?.menuBarArtwork
            ?? artworkSnapshot?.profile.components.first { $0.id == id }?.menuBarArtwork
        return loadArtwork(reference)
    }

    private func loadArtwork(_ reference: ArtworkReference?) -> NSImage? {
        guard let reference, let resources = (connected ? snapshot?.resourcesURL : nil) ?? resourcesURL,
              let url = try? BundleValidator.contained(reference.path, in: resources),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = reference.isTemplate
        return image
    }
}

enum PopupArtworkLayout {
    static let popupWidth: CGFloat = 360
    static let padding: CGFloat = 16
    static let spacing: CGFloat = 10
    static let componentHeight: CGFloat = 108
    static let productHeight: CGFloat = 144
    static var contentWidth: CGFloat { popupWidth - padding * 2 }

    static func imageWidth(_ size: NSSize, height: CGFloat, availableWidth: CGFloat) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return min(height, availableWidth) }
        return min(availableWidth, height * size.width / size.height)
    }

    static func componentWidth(count: Int, availableWidth: CGFloat) -> CGFloat {
        (availableWidth - CGFloat(max(0, count - 1)) * spacing) / CGFloat(max(1, count))
    }
}
