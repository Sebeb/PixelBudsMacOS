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
        }
        let sources = try JSONDecoder().decode([Source].self, from: Data(contentsOf: resources.appendingPathComponent("Artwork/Sources.json")))
        XCTAssertEqual(Set(sources.map(\.model)), Set(Catalog.models.map(\.code)))
        XCTAssertEqual(sources.count, Catalog.models.count)
        for source in sources {
            XCTAssertEqual(source.imageURL.scheme, "https")
            XCTAssertEqual(source.sourcePage.scheme, "https")
            let data = try Data(contentsOf: resources.appendingPathComponent(source.resource))
            XCTAssertEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), source.sha256, source.model)
        }
    }
}
