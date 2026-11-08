import AppKit
import XCTest
import HeadphoneCore
@testable import GoogleProvider

final class GoogleArtworkTests: XCTestCase {
    func testModelIDsAreBigEndianAcrossFragmentedAndCombinedFrames() {
        var parser = GFPSModelIDParser()
        XCTAssertEqual(parser.receive(Data([3,1])), [])
        XCTAssertEqual(parser.receive(Data([0,3,0x02])), [])
        XCTAssertEqual(parser.receive(Data([0xfc,0x97,3,3,0,3,1,2,3,3,1,0,3,0x6e,0xda,0xf7])), [195735,7265015])
        XCTAssertEqual(parser.receive(Data([3,1,0,2,1,2,3,1,0,3,0,0,0])), [0])
    }
    func testExactColorAndPersonalNameNeverDetermineCapabilities() throws {
        let expected: [(UInt32, String?, String?)] = [
            (7265015, GoogleProfiles.id + ".pro", "Charcoal"), (567679, GoogleProfiles.id + ".pro", "Bay"),
            (195735, GoogleProfiles.id + ".pro2", "Hazel"), (12934265, GoogleProfiles.id + ".pro2", "Porcelain"),
            (3073403, GoogleProfiles.id + ".pro2", "Peony"), (14298545, GoogleProfiles.id + ".pro2", "Moonstone"),
            (9135787, nil, "Dark Olive")]
        for (id, model, color) in expected {
            let record = try XCTUnwrap(GoogleArtwork.records.first { $0.id == id })
            XCTAssertEqual(record.modelID, model)
            XCTAssertEqual(record.color, color)
        }
        for id: UInt32 in [5912229,14187070,13165096,381966,12686327] {
            XCTAssertFalse(GoogleArtwork.records.contains { $0.id == id })
        }
        XCTAssertFalse(GoogleArtwork.records.contains { $0.id == 0xffffff })
        let moonstone = try XCTUnwrap(GoogleArtwork.records.first { $0.id == 14298545 })
        XCTAssertEqual(moonstone.variant.components.first { $0.id == "case" }?.popupArtwork?.path, "FastPair-76af7b8b0cb83da8.png")
        XCTAssertTrue(GoogleProfiles.manifest.models.allSatisfy { profile in
            profile.artworkVariants.allSatisfy { variant in GoogleArtwork.records.first { String($0.id) == variant.id }?.modelID == profile.id }
        })
    }
    func testCatalogIDsAreUniqueAndEveryBundledPictureDecodes() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/GoogleProvider/Resources")
        XCTAssertEqual(GoogleArtwork.records.count, 24)
        XCTAssertEqual(Set(GoogleArtwork.records.map(\.id)).count, 24)
        for record in GoogleArtwork.records {
            for name in [record.left, record.caseUnit, record.right] where name != "Unknown-Case" {
                let image = try XCTUnwrap(NSImage(contentsOf: resources.appendingPathComponent(name + ".png")))
                XCTAssertEqual(image.representations.first?.pixelsWide, 512)
                XCTAssertEqual(image.representations.first?.pixelsHigh, 512)
            }
        }
    }
}
