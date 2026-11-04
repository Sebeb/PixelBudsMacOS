import AppKit
import HeadphoneCore

/// Display-only alternatives supplied by the active provider profile.
struct DeviceArtwork: Identifiable, Equatable {
    let variant: ArtworkVariant
    let resourcesURL: URL?
    var id: String { variant.id }
    var label: String { variant.name }
    var left: String { asset(componentID: "left") }
    func asset(componentID: String) -> String {
        guard let path = variant.components.first(where: { $0.id == componentID })?.popupArtwork?.path else { return "Unknown" }
        return resourcesURL?.appendingPathComponent(path).path ?? "Unknown"
    }
    static func resolved(profile: ModelProfile, reported: String?, selected: String?, resourcesURL: URL?) -> Self? {
        guard let id = reported ?? selected, let variant = profile.artworkVariants.first(where: { $0.id == id }) else { return nil }
        return Self(variant: variant, resourcesURL: resourcesURL)
    }
    static func resourceURL(_ name: String, extension ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext) ?? Bundle.module.url(forResource: name, withExtension: ext)
    }
}
