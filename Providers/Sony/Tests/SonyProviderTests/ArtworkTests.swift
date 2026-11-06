import AppKit
import CryptoKit
import XCTest
@testable import SonyProvider

final class ArtworkTests: XCTestCase {
    private var resources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources")
    }

    func testEveryConfirmedModelHasItsOwnDecodableProductPhotoAndStatusArtwork() throws {
        for model in Catalog.models {
            let profile = Catalog.profile(model)
            let photo = try XCTUnwrap(profile.popupArtwork)
            XCTAssertFalse(photo.isTemplate)
            XCTAssertTrue(photo.path.contains(model.code + "-Product."))
            XCTAssertNotNil(NSImage(contentsOf: resources.appendingPathComponent(photo.path)), model.code)
            for component in profile.components {
                let status = try XCTUnwrap(component.menuBarArtwork)
                XCTAssertTrue(status.isTemplate)
                XCTAssertTrue(status.path.contains(model.code + "-"))
                XCTAssertFalse(status.path.contains("Placeholder"))
                let image = try XCTUnwrap(NSImage(contentsOf: resources.appendingPathComponent(status.path)))
                XCTAssertEqual(image.size, NSSize(width: 24, height: 24))
            }
            if model.isHeadset {
                XCTAssertEqual(profile.components.first?.popupArtwork, photo)
            } else {
                // The shared popup shows this whole-product photo once above battery rows.
                XCTAssertTrue(profile.components.allSatisfy { $0.popupArtwork == nil })
            }
        }
    }

    func testVisiblyDifferentXM4AndXM5HaveDifferentStatusGeometry() throws {
        let xm4 = try Data(contentsOf: resources.appendingPathComponent("Artwork/WH-1000XM4-Headset.svg"))
        let xm5 = try Data(contentsOf: resources.appendingPathComponent("Artwork/WH-1000XM5-Headset.svg"))
        XCTAssertNotEqual(xm4, xm5)
    }

    func testStatusSilhouettesRenderAtNativeMenuBarSize() throws {
        for model in Catalog.models {
            for component in Catalog.profile(model).components {
                let artwork = try XCTUnwrap(component.menuBarArtwork)
                let image = try XCTUnwrap(NSImage(contentsOf: resources.appendingPathComponent(artwork.path)))
                let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 18, pixelsHigh: 18, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
                image.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
                NSGraphicsContext.restoreGraphicsState()
                let visible = (0..<18).reduce(0) { total, y in
                    total + (0..<18).filter { x in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 }.count
                }
                XCTAssertGreaterThan(visible, 12, artwork.path)
                XCTAssertLessThan(visible, 280, artwork.path)
            }
        }
    }

    func testEveryProductPhotoIsACutoutRatherThanAnOpaquePhotoWithAlphaPadding() throws {
        for model in Catalog.models {
            let artwork = try XCTUnwrap(Catalog.profile(model).popupArtwork)
            let data = try Data(contentsOf: resources.appendingPathComponent(artwork.path))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            XCTAssertTrue(bitmap.hasAlpha, model.code)
            var clear = 0
            var solid = 0
            // Sample throughout the image, including its interior. Alpha padding
            // alone previously let white rectangular source photos look valid.
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                    let alpha = try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent
                    if alpha < 0.02 { clear += 1 }
                    if alpha > 0.9 { solid += 1 }
                }
            }
            XCTAssertGreaterThan(clear, solid, model.code)
            XCTAssertGreaterThan(solid, 100, model.code)
        }
    }

    func testLightProductMaterialsAndLinkBudsOpeningSurviveExtraction() throws {
        for model in ["WF-L900", "WF-LS900N", "WF-C710N", "WF-SP700N", "WH-1000XX"] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: resources.appendingPathComponent("Artwork/\(model)-Product.png"))))
            var lightMaterial = 0
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                    let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                    if color.alphaComponent > 0.9 && min(color.redComponent, color.greenComponent, color.blueComponent) > 0.6 {
                        lightMaterial += 1
                    }
                }
            }
            XCTAssertGreaterThan(lightMaterial, 500, model)
        }
        let rings = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: resources.appendingPathComponent("Artwork/WF-L900-Product.png"))))
        let opening = try XCTUnwrap(rings.colorAt(x: Int(Double(rings.pixelsWide) * 242 / 626), y: Int(Double(rings.pixelsHigh) * 279 / 470)))
        XCTAssertLessThan(opening.alphaComponent, 0.02)
    }

    func testDiscoveredTopologyRemainsIndependentOfArtworkIdentity() throws {
        let model = try XCTUnwrap(Catalog.model(reportedName: "WF-1000XM5"))
        let noCase = Catalog.components(headset: false, caseBattery: false, model: model)
        XCTAssertEqual(noCase.map(\.id), ["left", "right"])
        XCTAssertTrue(noCase.allSatisfy { $0.popupArtwork == nil })
        let singleBattery = Catalog.components(headset: true, model: model)
        XCTAssertEqual(singleBattery.map(\.id), ["headset"])
        XCTAssertTrue(try XCTUnwrap(singleBattery.first?.menuBarArtwork).path.contains("Placeholder"))
        XCTAssertTrue(Catalog.familyProfile(.v1).components.isEmpty)
        XCTAssertTrue(try XCTUnwrap(Catalog.familyProfile(.v1).popupArtwork).path.contains("Placeholder"))
    }

    func testPhotoProvenanceCoversCatalogAndMatchesBundledBytes() throws {
        struct Source: Decodable {
            var model: String
            var resource: String
            var imageURL: URL
            var sourcePage: URL
            var sha256: String
            var sourceSha256: String
            var sourceBytes: Int
            var modifications: String
            var hasTransparency: Bool
        }
        let sources = try JSONDecoder().decode([Source].self, from: Data(contentsOf: resources.appendingPathComponent("Artwork/Sources.json")))
        XCTAssertEqual(Set(sources.map(\.model)), Set(Catalog.models.map(\.code)))
        XCTAssertEqual(sources.count, Catalog.models.count)
        for source in sources {
            XCTAssertEqual(source.imageURL.scheme, "https")
            XCTAssertEqual(source.sourcePage.scheme, "https")
            XCTAssertEqual(source.sourceSha256.count, 64, source.model)
            XCTAssertGreaterThan(source.sourceBytes, 0, source.model)
            XCTAssertNotEqual(source.sha256, source.sourceSha256, source.model)
            XCTAssertTrue(source.modifications.contains("Generated derivative"), source.model)
            XCTAssertTrue(source.hasTransparency, source.model)
            let data = try Data(contentsOf: resources.appendingPathComponent(source.resource))
            XCTAssertEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), source.sha256, source.model)
        }
    }
}
