import AppKit

import XCTest
@testable import PixelBudsBar

@MainActor
final class DeviceArtworkTests: XCTestCase {
    func testModelIDsAreBigEndianAndSurviveFragmentedAndCombinedFrames() {
        var parser = GFPSModelIDParser()
        XCTAssertEqual(parser.receive(Data([3, 1])), [])
        XCTAssertEqual(parser.receive(Data([0, 3, 0x02])), [])
        XCTAssertEqual(parser.receive(Data([0xfc, 0x97, 3, 3, 0, 3, 1, 2, 3,
                                            3, 1, 0, 3, 0x6e, 0xda, 0xf7])), [195735, 7265015])
        XCTAssertEqual(parser.receive(Data([3, 1, 0, 2, 1, 2, 3, 1, 0, 3, 0, 0, 0])), [0])
    }

    func testLatestIdentityIsBufferedBeforeSessionListenerStarts() async {
        let (stream, continuation) = AsyncStream<UInt32>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.yield(7265015)
        continuation.yield(195735)
        continuation.finish()
        var values: [UInt32] = []
        for await id in stream { values.append(id) }
        XCTAssertEqual(values, [195735])
    }

    func testVerifiedIDsIdentifyModelAndExactColorDespiteRenaming() {
        let fixtures: [(UInt32, BudsConnection.Model, String)] = [
            (7265015, .gen1, "Charcoal"), (567679, .gen1, "Bay"),
            (195735, .gen2, "Hazel"), (12934265, .gen2, "Porcelain"),
            (3073403, .gen2, "Peony"), (14298545, .gen2, "Moonstone"),
            (9135787, .unknown, "Dark Olive")
        ]
        for (id, expected, color) in fixtures {
            var retained = BudsDisplayState(deviceID: "A", deviceName: "Pixel Buds Pro", model: .gen1)
            retained.reportedModelID = id
            let presentation = PopupPresentation(snapshot: nil, retained: retained, connection: .idle)
            XCTAssertEqual(presentation.deviceModel, expected)
            XCTAssertEqual(presentation.artwork?.retailColor, color)
        }
        XCTAssertNotEqual(DeviceArtwork.find(7265015)?.left, DeviceArtwork.find(567679)?.left)
    }

    func testAutomaticIdentityWinsAndUnknownNeverBorrowsManualOrProImages() {
        XCTAssertEqual(DeviceArtwork.resolved(reported: 195735, selected: 7265015, model: .gen1)?.id, 195735)
        XCTAssertNil(DeviceArtwork.resolved(reported: 0xffffff, selected: 7265015, model: .gen1))
        XCTAssertNil(DeviceArtwork.resolved(reported: nil, selected: nil, model: .gen1))
        XCTAssertNil(DeviceArtwork.resolved(reported: nil, selected: 195735, model: .gen1))
        XCTAssertEqual(DeviceArtwork.resolved(reported: nil, selected: 567679, model: .gen1)?.id, 567679)
        // These published records have component imagery inconsistent with their model name.
        for id: UInt32 in [5912229, 14187070, 13165096, 381966, 12686327] {
            XCTAssertNil(DeviceArtwork.find(id))
        }
        var retained = BudsDisplayState(deviceID: "A", deviceName: "Renamed", model: .gen2)
        retained.reportedModelID = 0xffffff
        retained.selectedArtworkID = 195735
        let presentation = PopupPresentation(snapshot: nil, retained: retained, connection: .idle)
        XCTAssertEqual(presentation.deviceModel, .unknown)
        XCTAssertFalse(presentation.modes.contains(.adaptive))
        XCTAssertTrue(presentation.components.allSatisfy { $0.assetName.hasPrefix("Unknown-") })
        XCTAssertTrue(presentation.components.allSatisfy { $0.image.isValid })
    }

    func testSelectionsAndReportedIdentityPersistPerDeviceAndDecodeOldHistory() throws {
        let suite = "DeviceArtworkTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var a = BudsDisplayState(deviceID: "AA", deviceName: "Same name", model: .gen1)
        a.selectedArtworkID = 567679
        a.save(defaults: defaults)
        var b = BudsDisplayState(deviceID: "BB", deviceName: "Same name", model: .gen2)
        b.reportedModelID = 12934265
        b.save(defaults: defaults)
        XCTAssertEqual(BudsDisplayState.load(deviceID: "AA", defaults: defaults)?.selectedArtworkID, 567679)
        XCTAssertNil(BudsDisplayState.load(deviceID: "AA", defaults: defaults)?.reportedModelID)
        XCTAssertNil(BudsDisplayState.load(deviceID: "BB", defaults: defaults)?.selectedArtworkID)
        XCTAssertEqual(BudsDisplayState.load(deviceID: "BB", defaults: defaults)?.reportedModelID, 12934265)
        a.selectedArtworkID = nil
        a.save(defaults: defaults)
        XCTAssertNil(BudsDisplayState.load(deviceID: "AA", defaults: defaults)?.selectedArtworkID)
        XCTAssertEqual(BudsDisplayState.load(deviceID: "BB", defaults: defaults), b)
        let old = Data(#"{"deviceID":"old","deviceName":"Buds","model":"gen1"}"#.utf8)
        let decoded = try JSONDecoder().decode(BudsDisplayState.self, from: old)
        XCTAssertNil(decoded.reportedModelID)
        XCTAssertNil(decoded.selectedArtworkID)
    }

    func testCatalogHasUniqueIDsAndEveryBundledAssetDecodes() throws {
        XCTAssertEqual(Set(DeviceArtwork.catalog.map(\.id)).count, DeviceArtwork.catalog.count)
        XCTAssertEqual(DeviceArtwork.catalog.count, 24)
        for artwork in DeviceArtwork.catalog {
            for kind in PopupComponent.Kind.allCases {
                let url = try XCTUnwrap(DeviceArtwork.resourceURL(artwork.asset(for: kind), extension: "png"))
                let image = try XCTUnwrap(NSImage(contentsOf: url))
                XCTAssertEqual(image.representations.first?.pixelsWide, 512)
                XCTAssertEqual(image.representations.first?.pixelsHigh, 512)
            }
        }
    }
}
