import XCTest
import HeadphoneCore

final class FeatureDescriptionTests: XCTestCase {
    func testLegacyDescriptorDecodesWithoutDescriptions() throws {
        let json = #"{"id":"common.equalizer","name":"Equalizer","verification":"verified","access":"readWrite","editor":"equalizer","eqBands":[{"id":"bass","name":"Bass","gain":{"minimum":-6,"maximum":6,"step":1}}]}"#
        let descriptor = try JSONDecoder().decode(FeatureDescriptor.self, from: Data(json.utf8))
        XCTAssertNil(descriptor.summary)
        XCTAssertNil(descriptor.eqBands.first?.summary)
        XCTAssertNotNil(CommonFeatureDescriptions.summary(for: descriptor))
    }

    func testProviderSummaryWinsAndRoundTrips() throws {
        let descriptor = FeatureDescriptor(id: CommonFeature.equalizer, name: "Equalizer", verification: .verified,
            access: .readWrite, editor: .equalizer,
            eqBands: [.init(id: "bass", name: "Bass", gain: .init(minimum: -6, maximum: 6, step: 1), summary: "Adjust bass.")],
            summary: "Provider behavior.")
        let decoded = try JSONDecoder().decode(FeatureDescriptor.self, from: JSONEncoder().encode(descriptor))
        XCTAssertEqual(decoded, descriptor)
        XCTAssertEqual(CommonFeatureDescriptions.summary(for: decoded), "Provider behavior.")
    }

    func testUnknownFeaturesAndConversationBehaviorAreNotGuessed() {
        for id in ["vendor.unknown", CommonFeature.conversationDetection] {
            let descriptor = FeatureDescriptor(id: id, name: "Setting", verification: .untested, access: .readWrite, editor: .toggle)
            XCTAssertNil(CommonFeatureDescriptions.summary(for: descriptor))
        }
    }

    func testPresetOnlyFallbackAndExplicitSuppression() {
        var descriptor = FeatureDescriptor(id: CommonFeature.equalizer, name: "Equalizer", verification: .verified,
            access: .readWrite, editor: .equalizer)
        XCTAssertEqual(CommonFeatureDescriptions.summary(for: descriptor), "Choose a sound preset.")
        descriptor.summary = ""
        XCTAssertNil(CommonFeatureDescriptions.summary(for: descriptor))
    }
    func testBandEffectsRequireKnownValidFrequency() {
        for frequency in [nil, Double.nan, Double.infinity, -1, 0] as [Double?] {
            XCTAssertNil(CommonFeatureDescriptions.bandSummary(frequencyHz: frequency))
        }
        for frequency in [63.0, 400, 2500, 16000] {
            XCTAssertNotNil(CommonFeatureDescriptions.bandSummary(frequencyHz: frequency))
        }
    }

}
