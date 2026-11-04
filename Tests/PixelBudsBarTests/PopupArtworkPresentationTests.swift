import XCTest
import SwiftUI
import HeadphoneCore
@testable import PixelBudsBar

@MainActor
final class PopupArtworkPresentationTests: XCTestCase {
    private func resources() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let image = NSImage(size: NSSize(width: 200, height: 100), flipped: false) { rect in
            NSColor.systemBlue.setFill(); rect.fill(); return true
        }
        let data = try XCTUnwrap(image.tiffRepresentation)
        try data.write(to: root.appendingPathComponent("product.tiff"))
        return root
    }

    private func presentation(resources: URL, componentPhoto: Bool) -> PopupPresentation {
        let reference = ArtworkReference(path: "product.tiff", accessibilityLabel: "Product")
        let profile = ModelProfile(id: "fixture.buds", manufacturer: "Fixture", name: "Buds", verification: .untested,
            components: [.init(id: "left", role: .left, name: "Left", menuBarArtwork: reference,
                               popupArtwork: componentPhoto ? reference : nil),
                         .init(id: "right", role: .right, name: "Right", menuBarArtwork: reference)],
            features: [], popupArtwork: reference)
        let value = DeviceSnapshot(context: .init(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture"),
            profile: profile, revision: 1, components: [.init(id: "left", batteryPercent: 10),
                                                     .init(id: "right", batteryPercent: 100)], features: [])
        let display = BudsDisplayState(neutral: value, deviceID: "fixture", deviceName: "Buds",
                                      model: PresentationModel(profile: profile))
        return PopupPresentation(snapshot: nil, retained: display, connection: .idle, resourcesURL: resources)
    }

    func testWholeProductArtworkIsUsedOnlyWithoutComponentPhotographs() throws {
        let root = try resources()
        let whole = presentation(resources: root, componentPhoto: false)
        XCTAssertEqual(whole.productImage?.size, NSSize(width: 200, height: 100))
        XCTAssertEqual(whole.components.count, 2)
        XCTAssertNotNil(whole.componentStatusImage(id: "left"))
        XCTAssertNil(presentation(resources: root, componentPhoto: true).productImage)
    }

    func testBatteryWidthMatchesScaledImageInsteadOfPopupWidth() {
        let portrait = PopupArtworkLayout.imageWidth(NSSize(width: 80, height: 100), height: 108,
                                                     availableWidth: PopupArtworkLayout.contentWidth)
        XCTAssertEqual(portrait, 86.4, accuracy: 0.01)
        XCTAssertLessThan(portrait, PopupArtworkLayout.contentWidth)
        let column = PopupArtworkLayout.componentWidth(count: 3, availableWidth: PopupArtworkLayout.contentWidth)
        let wide = PopupArtworkLayout.imageWidth(NSSize(width: 200, height: 100), height: 108, availableWidth: column)
        XCTAssertEqual(wide, column)
        XCTAssertEqual(wide * 3 + PopupArtworkLayout.spacing * 2, PopupArtworkLayout.contentWidth, accuracy: 0.01)
    }

    func testRenderWholeProductAndIndividualComponentLayouts() throws {
        guard let output = ProcessInfo.processInfo.environment["POPUP_ARTWORK_EVIDENCE"] else { return }
        let root = try resources()
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        for whole in [true, false] {
            for dark in [true, false] {
                let renderer = ImageRenderer(content: PopupContentView(presentation: presentation(resources: root, componentPhoto: !whole))
                    .background(dark ? Color.black : Color.white).environment(\.colorScheme, dark ? .dark : .light))
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.cgImage)
                let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: output).appendingPathComponent("\(whole ? "hero" : "components")-\(dark ? "dark" : "light").png"))
            }
        }
    }
}
