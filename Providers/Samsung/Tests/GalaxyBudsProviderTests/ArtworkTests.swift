import AppKit
import CryptoKit
import XCTest
@testable import GalaxyBudsProvider

final class ArtworkTests: XCTestCase {
    private var resources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
    }

    func testEveryMainlineModelHasExactProductAndComponentSilhouettes() throws {
        XCTAssertEqual(Catalog.inScopeModels.count, 10)
        var photos = Set<String>()
        var silhouettes = Set<Data>()
        for model in Catalog.inScopeModels {
            let profile = Catalog.profile(model)
            let photo = try XCTUnwrap(profile.popupArtwork)
            XCTAssertFalse(photo.isTemplate)
            XCTAssertTrue(photo.path.hasSuffix("-Product.png"))
            XCTAssertTrue(photos.insert(photo.path).inserted)
            let image = try XCTUnwrap(NSImage(contentsOf: resources.appendingPathComponent(photo.path)))
            XCTAssertGreaterThan(image.size.width, 300)
            XCTAssertTrue(profile.components.allSatisfy { $0.popupArtwork == nil })
            let menu = try XCTUnwrap(profile.menuBarArtwork)
            XCTAssertTrue(menu.isTemplate)
            XCTAssertTrue(silhouettes.insert(try Data(contentsOf: resources.appendingPathComponent(menu.path))).inserted)
            for component in profile.components {
                let art = try XCTUnwrap(component.menuBarArtwork)
                XCTAssertTrue(art.isTemplate)
                XCTAssertFalse(art.path.contains("Placeholder"))
                let icon = try XCTUnwrap(NSImage(contentsOf: resources.appendingPathComponent(art.path)))
                XCTAssertEqual(icon.size, NSSize(width: 24, height: 24))
            }
        }
        for id in [Catalog.sppNewFamilyID, Catalog.standardFamilyID] {
            XCTAssertTrue(try XCTUnwrap(Catalog.familyProfile(id: id).menuBarArtwork).path.contains("Placeholder"))
        }
    }

    func testProductPhotosMatchRecordedManufacturerSources() throws {
        struct Source: Decodable { let model: String; let page: URL; let image: URL; let file: String; let sha256: String }
        let sources = try JSONDecoder().decode([Source].self, from: Data(contentsOf: resources.appendingPathComponent("Artwork/sources.json")))
        XCTAssertEqual(sources.count, 10)
        for source in sources {
            XCTAssertEqual(source.page.host, "www.samsung.com")
            XCTAssertEqual(source.image.host, "images.samsung.com")
            let data = try Data(contentsOf: resources.appendingPathComponent("Artwork/" + source.file))
            XCTAssertEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), source.sha256, source.model)
        }
    }
}
