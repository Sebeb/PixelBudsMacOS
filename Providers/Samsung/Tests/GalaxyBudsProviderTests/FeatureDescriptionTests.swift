import XCTest
import HeadphoneCore
@testable import GalaxyBudsProvider

final class FeatureDescriptionTests: XCTestCase {
    func testCatalogEditableFeaturesHaveDescriptions() {
        for profile in Catalog.profiles {
            for feature in profile.features where feature.access != .readOnly {
                XCTAssertNotNil(CommonFeatureDescriptions.summary(for: feature), feature.id)
            }
        }
    }
}
