import XCTest
import HeadphoneCore
@testable import SonyProvider

final class AudioPresentationTests: XCTestCase {
    func testDiscoveredSettingsHaveDescriptions() {
        var discovery = Discovery(family: .v2)
        discovery.noiseCancelling = true
        discovery.ambient = true
        discovery.adaptiveAmbient = true
        discovery.speakToChat = true
        discovery.equalizer = true
        discovery.bandCount = 10
        discovery.dsee = true
        discovery.autoPause = true
        discovery.voiceGuidance = true
        for feature in discovery.features where feature.access != .readOnly {
            XCTAssertNotNil(CommonFeatureDescriptions.summary(for: feature), feature.id)
            XCTAssertTrue(feature.eqBands.allSatisfy { $0.summary != nil })
        }
    }

    func testDiscoveredEQAndBassShareAudioGroup() throws {
        var discovery = Discovery(family: .v1)
        discovery.equalizer = true
        discovery.bandCount = 5
        discovery.dsee = true
        let ids = [CommonFeature.equalizer, Catalog.customEqualizerFeature, Catalog.clearBassFeature]
        for id in ids {
            let descriptor = try XCTUnwrap(discovery.features.first { $0.id == id })
            XCTAssertEqual(descriptor.section, .audio)
            XCTAssertEqual(descriptor.groupID, CommonFeature.equalizer)
        }
        XCTAssertEqual(discovery.features.first { $0.id == Catalog.dseeFeature }?.section, .audio)
        let custom = try XCTUnwrap(discovery.features.first { $0.id == Catalog.customEqualizerFeature })
        XCTAssertEqual(custom.eqBands.compactMap(\.frequencyHz), [400, 1000, 2500, 6300, 16000])
        XCTAssertEqual(custom.eqBands.first?.gain.step, 1)
        XCTAssertEqual(custom.eqBands.first?.gain.unit, "step")
    }
}
