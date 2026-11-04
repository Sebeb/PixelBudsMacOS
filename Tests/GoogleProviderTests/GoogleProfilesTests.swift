import XCTest
@testable import GoogleProvider
import HeadphoneCore
import Maestro

final class GoogleProfilesTests: XCTestCase {
    func testProfilesSeparateModelCapabilityFromArtworkIdentity() {
        let first = GoogleProfiles.profile(secondGeneration: false)
        let second = GoogleProfiles.profile(secondGeneration: true)
        XCTAssertEqual(first.components.count, 3)
        XCTAssertFalse(first.features.first { $0.id == CommonFeature.noiseControl }!.choices.contains { $0.id == "adaptive" })
        XCTAssertTrue(second.features.first { $0.id == CommonFeature.noiseControl }!.choices.contains { $0.id == "adaptive" })
        XCTAssertEqual(first.features.first { $0.id == GoogleProfiles.otts }?.access, .readOnly)
        XCTAssertTrue(second.components.allSatisfy { $0.popupArtwork != nil && $0.menuBarArtwork != nil })
    }
    func testBalanceMappingAndUnknownGestureRemainExplicit() {
        XCTAssertEqual(GoogleProvider.balance(200), -100)
        XCTAssertEqual(GoogleProvider.balance(199), 100)
        XCTAssertEqual(GoogleProvider.balance(0), 0)
        var control = MaestroPw_GestureControl()
        control.left.type.value = .UNRECOGNIZED(999)
        control.right.type.value = .actionTargetAssistantQuery
        XCTAssertEqual(GoogleProvider.gestures(control), .assignments(["left": "firmware:999", "right": "assistant"]))
    }

}
