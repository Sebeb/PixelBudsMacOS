import HeadphoneCore
import XCTest
@testable import GalaxyBudsProvider

final class NoiseCategoryTests: XCTestCase {
    func testCommonNoiseModesUseCanonicalPresentationCategories() {
        let canonicalCategories: Set<String> = ["off", "cancellation", "transparency", "adaptive"]
        var checkedCancellation = false
        for profile in Catalog.profiles {
            for feature in profile.features where feature.id == CommonFeature.noiseControl {
                for mode in feature.noiseModes {
                    XCTAssertTrue(canonicalCategories.contains(mode.category), "\(profile.id): \(mode.id) uses \(mode.category)")
                    if mode.id == "noiseCancelling" {
                        XCTAssertEqual(mode.category, "cancellation", profile.id)
                        checkedCancellation = true
                    }
                    if mode.id == "off" { XCTAssertEqual(mode.category, "off", profile.id) }
                    if mode.id == "ambient" { XCTAssertEqual(mode.category, "transparency", profile.id) }
                }
                XCTAssertEqual(feature.choices.map(\.id), feature.noiseModes.map(\.id))
            }
        }
        XCTAssertTrue(checkedCancellation)
    }
}
