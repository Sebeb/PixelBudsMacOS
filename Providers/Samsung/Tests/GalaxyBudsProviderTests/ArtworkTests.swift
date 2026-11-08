import AppKit
import CryptoKit
import XCTest
@testable import GalaxyBudsProvider

final class ArtworkTests: XCTestCase {
    private var resources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
    }

    func testComponentSourceLedgerCoversEveryEarbudAndMatchesOutputs() throws {
        struct Source: Decodable { let page: URL; let url: URL; let sha256: String }
        struct Record: Decodable {
            let model: String
            let pair: Source
            let caseUnit: Source
            let outputs: [String: String]
        }
        let ledger = try JSONDecoder().decode([Record].self, from: Data(contentsOf: resources.appendingPathComponent("Artwork/ComponentSources.json")))
        XCTAssertEqual(Set(ledger.map(\.model)), Set(Catalog.inScopeModels.compactMap { Catalog.artworkStem($0) }))
        for row in ledger {
            for source in [row.pair, row.caseUnit] {
                XCTAssertEqual(source.page.scheme, "https")
                XCTAssertEqual(source.url.scheme, "https")
                XCTAssertEqual(source.sha256.count, 64)
            }
            XCTAssertEqual(Set(row.outputs.keys), ["Left", "Right", "Case"])
            for (role, expected) in row.outputs {
                let data = try Data(contentsOf: resources.appendingPathComponent("Artwork/\(row.model)-\(role)-Product.png"))
                XCTAssertEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), expected)
            }
        }
    }

    func testComponentPhotosHaveTransparentMarginsAndBalancedEarbudSizes() throws {
        for profile in Catalog.inScopeModels.map { Catalog.profile($0) } {
            guard profile.components.contains(where: { $0.role == .left }) else { continue }
            var sizes: [String: CGSize] = [:]
            for component in profile.components {
                let reference = try XCTUnwrap(component.popupArtwork)
                let bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: resources.appendingPathComponent(reference.path))))
                XCTAssertEqual(bitmap.pixelsWide, 512, reference.path)
                XCTAssertEqual(bitmap.pixelsHigh, 512, reference.path)
                var minX = 512, minY = 512, maxX = 0, maxY = 0, solid = 0
                for y in stride(from: 0, to: 512, by: 4) {
                    for x in stride(from: 0, to: 512, by: 4) {
                        let alpha = try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent
                        if alpha > 0.5 {
                            minX = min(minX, x); minY = min(minY, y)
                            maxX = max(maxX, x); maxY = max(maxY, y); solid += 1
                        }
                        if x < 24 || y < 24 || x > 488 || y > 488 {
                            XCTAssertLessThan(alpha, 0.02, reference.path)
                        }
                    }
                }
                XCTAssertGreaterThan(solid, 500, reference.path)
                XCTAssertLessThan(solid, 13000, reference.path)
                sizes[component.id] = CGSize(width: maxX - minX, height: maxY - minY)
            }
            let left = try XCTUnwrap(sizes["left"]), right = try XCTUnwrap(sizes["right"])
            XCTAssertEqual(left.width, right.width, accuracy: 44, profile.id)
            XCTAssertEqual(left.height, right.height, accuracy: 44, profile.id)
        }
    }

    func testSiliconeTipsRemainSeparatedFromBodiesAtMenuBarSize() throws {
        let openModels: Set<String> = ["samsung.galaxy-buds-live", "samsung.galaxy-buds3", "samsung.galaxy-buds4"]
        for profile in Catalog.inScopeModels.map { Catalog.profile($0) } where !openModels.contains(profile.id) {
            for component in profile.components where component.id == "left" || component.id == "right" {
                let reference = try XCTUnwrap(component.menuBarArtwork)
                let image = try XCTUnwrap(NSImage(contentsOf: resources.appendingPathComponent(reference.path)))
                let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 18, pixelsHigh: 18,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
                image.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
                NSGraphicsContext.restoreGraphicsState()
                var opaque = Set((0..<324).filter { index in
                    (bitmap.colorAt(x: index % 18, y: index / 18)?.alphaComponent ?? 0) > 0.5
                })
                var areas: [Int] = []
                while let start = opaque.first {
                    opaque.remove(start)
                    var queue = [start], count = 0
                    while let pixel = queue.popLast() {
                        count += 1
                        let x = pixel % 18, y = pixel / 18
                        for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                            guard (0..<18).contains(nx), (0..<18).contains(ny) else { continue }
                            let next = ny * 18 + nx
                            if opaque.remove(next) != nil { queue.append(next) }
                        }
                    }
                    if count >= 3 { areas.append(count) }
                }
                XCTAssertEqual(areas.count, 2, reference.path)
            }
        }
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
            for component in profile.components {
                let photo = try XCTUnwrap(component.popupArtwork)
                XCTAssertFalse(photo.isTemplate)
                XCTAssertTrue(photo.path.hasSuffix("-Product.png"))
                XCTAssertNotNil(NSImage(contentsOf: resources.appendingPathComponent(photo.path)))
            }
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
        struct Source: Decodable {
            let model: String
            let page: URL
            let image: URL
            let file: String
            let sha256: String
            let sourceSHA256: String?
            let edit: String?
        }
        let sources = try JSONDecoder().decode([Source].self, from: Data(contentsOf: resources.appendingPathComponent("Artwork/sources.json")))
        XCTAssertEqual(sources.count, 10)
        for source in sources {
            XCTAssertEqual(source.page.host, "www.samsung.com")
            XCTAssertEqual(source.image.host, "images.samsung.com")
            if source.edit != nil {
                XCTAssertEqual(source.sourceSHA256?.count, 64)
                XCTAssertNotEqual(source.sourceSHA256, source.sha256)
            }
            let data = try Data(contentsOf: resources.appendingPathComponent("Artwork/" + source.file))
            XCTAssertEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), source.sha256, source.model)
        }
    }

    func testProductPhotosHaveTransparentExteriorWithoutRectangularBackdrops() throws {
        for model in Catalog.inScopeModels {
            let photo = try XCTUnwrap(Catalog.profile(model).popupArtwork)
            let data = try Data(contentsOf: resources.appendingPathComponent(photo.path))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            XCTAssertTrue(bitmap.hasAlpha, photo.path)
            var transparent = 0
            var exteriorAlpha: CGFloat = 0
            // A PNG can have transparent letterboxing around an opaque white rectangle.
            // Sample the full exterior strip as well as overall alpha coverage.
            let marginX = max(1, bitmap.pixelsWide / 25)
            let marginY = max(1, bitmap.pixelsHigh / 10)
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    let alpha = try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent
                    if alpha < 0.01 { transparent += 1 }
                    if x < marginX || x >= bitmap.pixelsWide - marginX ||
                        y < marginY || y >= bitmap.pixelsHigh - marginY {
                        exteriorAlpha = max(exteriorAlpha, alpha)
                    }
                }
            }
            XCTAssertLessThan(exteriorAlpha, 0.02, photo.path)
            XCTAssertGreaterThan(Double(transparent) / Double(bitmap.pixelsWide * bitmap.pixelsHigh), 0.4, photo.path)
        }
    }

}
