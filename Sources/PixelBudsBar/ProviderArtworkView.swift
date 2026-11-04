import AppKit
import SwiftUI
import HeadphoneCore
import ExtensionRuntime

struct ProviderArtworkView: View {
    let reference: ArtworkReference?
    let bundleURL: URL?
    var size: CGFloat = 24

    static func image(reference: ArtworkReference?, bundleURL: URL?) -> NSImage? {
        guard let reference, let bundleURL,
              let url = try? BundleValidator.contained(reference.path, in: bundleURL.appendingPathComponent("Contents/Resources")),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = reference.isTemplate
        return image
    }

    var body: some View {
        let resolvedImage = Self.image(reference: reference, bundleURL: bundleURL)
        let label = reference.map { resolvedImage == nil ? "Missing artwork: \($0.accessibilityLabel)" : $0.accessibilityLabel } ?? "No artwork declared"
        Group {
            if let image = resolvedImage {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: reference == nil ? "minus.circle" : "photo.badge.exclamationmark")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(label)
        .help(label)
    }
}
