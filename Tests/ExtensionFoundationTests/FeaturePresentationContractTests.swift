import XCTest
import HeadphoneCore

final class FeaturePresentationContractTests: XCTestCase {
    func testLegacyAndFuturePresentationRemainUsable() throws {
        let legacy = Data(#"{"id":"example.eq","name":"EQ","verification":"experimental","access":"readWrite","editor":"equalizer"}"#.utf8)
        let descriptor = try JSONDecoder().decode(FeatureDescriptor.self, from: legacy)
        XCTAssertNil(descriptor.section)
        XCTAssertNil(descriptor.groupID)
        let future = Data(String(decoding: legacy, as: UTF8.self).dropLast().appending(",\"section\":\"future\"}").utf8)
        XCTAssertNil(try JSONDecoder().decode(FeatureDescriptor.self, from: future).section)
    }

    func testProviderAudioGroupingRoundTripsWithoutChangingSemantics() throws {
        let descriptor = FeatureDescriptor(id: "example.bass", name: "Bass", verification: .experimental,
            access: .readWrite, editor: .number, range: .init(minimum: -10, maximum: 10, step: 1),
            section: .audio, groupID: CommonFeature.equalizer)
        let decoded = try JSONDecoder().decode(FeatureDescriptor.self, from: JSONEncoder().encode(descriptor))
        XCTAssertEqual(decoded, descriptor)
        XCTAssertEqual(decoded.editor, .number)
        XCTAssertEqual(decoded.groupID, CommonFeature.equalizer)
    }
}
