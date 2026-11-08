import AppKit
import HeadphoneCore
import ExtensionRuntime

extension PopupPresentation {
    private var artworkSnapshot: DeviceSnapshot? {
        (connected ? snapshot?.neutral : nil) ?? retained?.neutral
    }

    /// Refresh only visual references from the installed catalog. Cached telemetry,
    /// topology and capabilities remain history, even when package paths change.
    var artworkProfile: ModelProfile? {
        guard var profile = artworkSnapshot?.profile else { return nil }
        guard !connected, let catalogProfile, catalogProfile.id == profile.id,
              profile.components.allSatisfy({ cached in
                  catalogProfile.components.contains { $0.id == cached.id && $0.role == cached.role }
              }) else { return profile }
        profile.menuBarArtwork = catalogProfile.menuBarArtwork
        profile.popupArtwork = catalogProfile.popupArtwork
        profile.artworkVariants = catalogProfile.artworkVariants
        profile.components = profile.components.map { component in
            var result = component
            let current = catalogProfile.components.first { $0.id == component.id && $0.role == component.role }!
            result.menuBarArtwork = current.menuBarArtwork
            result.popupArtwork = current.popupArtwork
            return result
        }
        return profile
    }

    /// A complete product render appears once when the provider has no component photographs.
    var productImage: NSImage? {
        guard let profile = artworkProfile,
              profile.components.allSatisfy({ component in
                  artwork?.variant.components.first { $0.id == component.id }?.popupArtwork == nil
                      && component.popupArtwork == nil
              }) else { return nil }
        return loadArtwork(artwork?.variant.popupArtwork ?? profile.popupArtwork)
    }

    func componentStatusImage(id: String) -> NSImage? {
        let reference = artwork?.variant.components.first { $0.id == id }?.menuBarArtwork
            ?? artworkProfile?.components.first { $0.id == id }?.menuBarArtwork
        return loadArtwork(reference)
    }

    /// Face the buds toward the center without exchanging battery or command identity.
    func componentPopupArtwork(_ descriptor: ComponentDescriptor) -> ArtworkReference? {
        func reference(for component: ComponentDescriptor) -> ArtworkReference? {
            artwork?.variant.components.first { $0.id == component.id }?.popupArtwork
                ?? component.popupArtwork
        }
        let opposite: ComponentRole? = descriptor.role == .left ? .right : descriptor.role == .right ? .left : nil
        if let opposite,
           let peer = artworkProfile?.components.first(where: { $0.role == opposite }),
           let image = reference(for: peer) {
            return image
        }
        return reference(for: descriptor)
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

    static func orderedComponents(_ components: [ComponentDescriptor]) -> [ComponentDescriptor] {
        guard components.count == 3,
              let left = components.first(where: { $0.role == .left }),
              let caseUnit = components.first(where: { $0.role == .caseUnit }),
              let right = components.first(where: { $0.role == .right }) else { return components }
        return [left, caseUnit, right]
    }

    static func imageWidth(_ size: NSSize, height: CGFloat, availableWidth: CGFloat) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return min(height, availableWidth) }
        return min(availableWidth, height * size.width / size.height)
    }

    static func componentWidth(count: Int, availableWidth: CGFloat) -> CGFloat {
        (availableWidth - CGFloat(max(0, count - 1)) * spacing) / CGFloat(max(1, count))
    }
}
