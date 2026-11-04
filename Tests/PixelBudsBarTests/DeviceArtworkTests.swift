import XCTest
import HeadphoneCore
@testable import PixelBudsBar

@MainActor
final class DeviceArtworkTests: XCTestCase {
    private func profile() -> ModelProfile {
        .init(id: "fixture.headset", manufacturer: "Fixture", name: "Headset", verification: .untested,
            components: [.init(id: "headset", role: .headset, name: "Headset")], features: [], artworkVariants: [
                .init(id: "blue", name: "Blue", components: [.init(id: "headset", popupArtwork: .init(path: "blue.png", accessibilityLabel: "Headset"))]),
                .init(id: "red", name: "Red")])
    }
    func testReportedVariantWinsAndUnknownReportNeverBorrowsSelectedColor() {
        let profile = profile()
        XCTAssertEqual(DeviceArtwork.resolved(profile: profile, reported: "red", selected: "blue", resourcesURL: nil)?.id, "red")
        XCTAssertNil(DeviceArtwork.resolved(profile: profile, reported: "unknown", selected: "blue", resourcesURL: nil))
        XCTAssertEqual(DeviceArtwork.resolved(profile: profile, reported: nil, selected: "blue", resourcesURL: nil)?.id, "blue")
        XCTAssertNil(DeviceArtwork.resolved(profile: profile, reported: nil, selected: "other-model-color", resourcesURL: nil))
        XCTAssertNil(DeviceArtwork.resolved(profile: profile, reported: nil, selected: nil, resourcesURL: nil))
    }
    func testLegacyHistoryPreservesIdentityAndPreferenceAndNewHistoryIsIdempotent() throws {
        let suite = "ArtworkMigration.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = Data(#"{"A":{"deviceID":"A","deviceName":"Personal name","model":"gen1","selectedArtworkID":567679,"reportedModelID":7265015,"leftBattery":0,"ancRaw":2}}"#.utf8)
        defaults.set(legacy, forKey: BudsDisplayState.cacheKey)
        var value = try XCTUnwrap(BudsDisplayState.load(deviceID: "A", defaults: defaults))
        XCTAssertEqual(value.deviceName, "Personal name")
        XCTAssertEqual(value.leftBattery, 0)
        XCTAssertEqual(value.anc, .active)
        XCTAssertEqual(value.selectedArtworkID, 567679)
        XCTAssertEqual(value.reportedModelID, 7265015)
        value.selectedVariantID = "blue"
        value.save(defaults: defaults)
        let once = try XCTUnwrap(BudsDisplayState.load(deviceID: "A", defaults: defaults))
        once.save(defaults: defaults)
        XCTAssertEqual(BudsDisplayState.load(deviceID: "A", defaults: defaults), once)
        XCTAssertNil(BudsDisplayState.load(deviceID: "B", defaults: defaults))
    }
    func testVariantSelectionIsDeviceScopedAndUnknownBatteryStaysUnknown() throws {
        let suite = "ArtworkSelection.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let context = SessionContext(instanceID: UUID(), sessionID: UUID(), deviceID: "A")
        var history = BudsDisplayState(neutral: .init(context: context, profile: profile(), revision: 1), deviceID: "A", deviceName: "Personal", model: .unknown)
        history.selectedVariantID = "blue"
        history.save(defaults: defaults)
        let devices = [PairedBuds(id: "A", name: "Personal", model: .unknown, connected: false), PairedBuds(id: "B", name: "Other", model: .unknown, connected: false)]
        let model = BudsViewModel(defaults: defaults, discoverDevices: { devices })
        XCTAssertEqual(model.effectiveArtworkSelection, "blue")
        XCTAssertEqual(model.appearanceChoices.map(\.id), ["blue", "red"])
        model.selectArtwork("red")
        XCTAssertEqual(model.effectiveArtworkSelection, "red")
        model.selectDevice("B")
        XCTAssertNil(model.effectiveArtworkSelection)
        model.selectDevice("A")
        XCTAssertEqual(model.effectiveArtworkSelection, "red")
        model.selectArtwork(nil)
        XCTAssertNil(model.effectiveArtworkSelection)
        XCTAssertNil(model.lastKnown?.leftBattery)
    }
}
