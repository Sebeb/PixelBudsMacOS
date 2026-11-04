import XCTest
import SwiftUI
import MaestroIOBluetooth
@testable import PixelBudsBar

@MainActor
final class PopupPresentationTests: XCTestCase {
    private func snapshot() -> BudsViewModel.BudsSnapshot {
        BudsViewModel.BudsSnapshot(
            model: .gen2, leftBatteryKnown: true, rightBatteryKnown: true,
            updatedAt: Date(), leftBattery: 0, leftCharging: true,
            rightBattery: 70, rightCharging: true, caseBattery: 80,
            caseChargingKnown: true, caseCharging: false, leftInCase: true,
            rightInCase: true, anc: .unknown, deviceName: "Pixel Buds Pro 2",
            supportsAdaptiveAnc: true)
    }

    private func history() -> BudsDisplayState {
        var value = BudsDisplayState(deviceID: "fixture", deviceName: "My Buds", model: .gen2)
        value.update(left: 12, right: 70, caseLevel: 80, anc: .aware)
        return value
    }

    func testDisconnectedRetainsLevelsAndSelectionWithoutCurrentStatus() {
        var stale = snapshot()
        stale.activeCodec = "AAC"
        stale.canRingBuds = true
        let value = PopupPresentation(snapshot: stale, retained: history(), connection: .idle)
        XCTAssertEqual(value.components.map(\.percent), [12, 80, 70])
        XCTAssertTrue(value.components.allSatisfy { !$0.available && $0.status == .disconnected })
        XCTAssertEqual(value.selectedAnc, .aware)
        XCTAssertFalse(value.ancEnabled)
        XCTAssertNil(value.codec)
        XCTAssertFalse(value.canRing)
        XCTAssertEqual(value.deviceName, "My Buds")
    }

    func testUnknownDoesNotInventZeroOrAdaptiveSupport() {
        let value = PopupPresentation(snapshot: nil, retained: nil, connection: .idle)
        XCTAssertTrue(value.components.allSatisfy { $0.percent == nil && $0.batteryLabel == "\u{2014}" })
        XCTAssertNil(value.selectedAnc)
        XCTAssertEqual(value.modes, [.off, .active, .aware])
        XCTAssertEqual(value.components.map(\.assetName),
                       ["Unknown-Left", "Unknown-Case", "Unknown-Right"])
    }

    func testChargingAndUnavailableComponentUseLiveKnowledge() {
        var live = snapshot()
        live.rightBatteryKnown = false
        live.activeCodec = "AAC"
        let value = PopupPresentation(snapshot: live, retained: history(), connection: .connected)
        XCTAssertEqual(value.components[0].status, .chargingInCase)
        XCTAssertEqual(value.components[0].batteryLabel, "0%")
        XCTAssertEqual(value.components[1].status, .connected)
        XCTAssertEqual(value.components[2].status, .disconnected)
        XCTAssertEqual(value.components[2].percent, 70)
        XCTAssertEqual(value.codec, "AAC")
        XCTAssertEqual(value.selectedAnc, .aware)
        XCTAssertFalse(value.ancEnabled)
        XCTAssertTrue(value.modes.contains(.adaptive))
    }

    func testLiveKnownAncOverridesHistoryAndEnablesControl() {
        var live = snapshot()
        live.leftInCase = false
        live.anc = .active
        let value = PopupPresentation(snapshot: live, retained: history(), connection: .connected)
        XCTAssertEqual(value.selectedAnc, .active)
        XCTAssertTrue(value.ancEnabled)
    }

    func testRingingRequiresCurrentConnectionAndConfirmedDeviceState() {
        var live = snapshot()
        live.canRingBuds = true
        XCTAssertFalse(PopupPresentation(snapshot: live, retained: nil, connection: .connected).isRinging)
        live.ringingComponents = 2
        XCTAssertTrue(PopupPresentation(snapshot: live, retained: nil, connection: .connected).isRinging)
        XCTAssertFalse(PopupPresentation(snapshot: live, retained: nil, connection: .idle).isRinging)
        live.canRingBuds = false
        XCTAssertFalse(PopupPresentation(snapshot: live, retained: nil, connection: .connected).isRinging)
    }

    func testOfficialPhotosLoadAtNativeResolutionForBothModels() {
        for artwork in DeviceArtwork.catalog {
            var retained = BudsDisplayState(deviceID: "fixture", deviceName: "Buds", model: artwork.model)
            retained.reportedModelID = artwork.id
            let value = PopupPresentation(snapshot: nil, retained: retained, connection: .idle)
            for component in value.components {
                if component.assetName.hasPrefix("Unknown-") {
                    XCTAssertTrue(component.image.isValid)
                } else {
                    XCTAssertEqual(component.image.representations.first?.pixelsWide, 512)
                    XCTAssertEqual(component.image.representations.first?.pixelsHigh, 512)
                }
            }
        }
    }

    // Opt-in rendering provides fixtures without constructing a Bluetooth view model.
    func testRenderFixturesWhenRequested() throws {
        guard let directory = ProcessInfo.processInfo.environment["POPUP_FIXTURE_DIRECTORY"] else { return }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        var partial = snapshot()
        partial.rightBatteryKnown = false
        var ringing = snapshot()
        ringing.canRingBuds = true
        ringing.ringingComponents = 2
        var ready = snapshot()
        ready.canRingBuds = true
        var fixtures: [(String, PopupPresentation)] = [
            ("ringing", PopupPresentation(snapshot: ringing, retained: nil, connection: .connected)),
            ("ring-ready", PopupPresentation(snapshot: ready, retained: nil, connection: .connected)),
            ("disconnected", PopupPresentation(snapshot: nil, retained: history(), connection: .idle)),
            ("charging", PopupPresentation(snapshot: snapshot(), retained: history(), connection: .connected)),
            ("one-unknown", PopupPresentation(snapshot: partial, retained: nil, connection: .connected)),
            ("unknown", PopupPresentation(snapshot: nil, retained: nil, connection: .idle))
        ]
        for artwork in DeviceArtwork.catalog where artwork.retailColor != nil {
            var retained = history()
            retained.model = artwork.model
            retained.reportedModelID = artwork.id
            retained.deviceName = artwork.label
            var live = snapshot()
            live.model = artwork.model
            live.reportedModelID = artwork.id
            live.deviceName = artwork.label
            live.supportsAdaptiveAnc = artwork.model.supportsAdaptiveAnc
            fixtures.append(("artwork-\(artwork.id)", PopupPresentation(snapshot: live, retained: retained, connection: .connected)))
        }
        for (name, presentation) in fixtures {
            for dark in [false, true] {
                let renderer = ImageRenderer(content: PopupContentView(presentation: presentation)
                    .background(dark ? Color.black : Color.white)
                    .environment(\.colorScheme, dark ? .dark : .light))
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.cgImage)
                let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
            }
        }
    }
}
