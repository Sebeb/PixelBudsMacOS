import XCTest
import HeadphoneCore
@testable import GoogleProvider

final class GoogleFeatureDescriptionTests: XCTestCase {
    func testEditableFeaturesHaveDescriptions() {
        for secondGeneration in [false, true] {
            let profile = GoogleProfiles.profile(secondGeneration: secondGeneration)
            for feature in profile.features where feature.access != .readOnly {
                XCTAssertNotNil(CommonFeatureDescriptions.summary(for: feature), feature.id)
                XCTAssertTrue(feature.eqBands.allSatisfy { $0.summary != nil })
            }
        }
    }
}
