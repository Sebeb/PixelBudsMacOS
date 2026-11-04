import XCTest
import HeadphoneCore
@testable import GalaxyBudsProvider

final class AudioPresentationTests: XCTestCase {
    func testPresetOnlyEQDeclaresAudioWithoutInventingBands() throws {
        for profile in Catalog.profiles {
            guard let equalizer = profile.features.first(where: { $0.id == CommonFeature.equalizer }) else { continue }
            XCTAssertEqual(equalizer.section, .audio)
            XCTAssertEqual(equalizer.groupID, CommonFeature.equalizer)
            XCTAssertTrue(equalizer.eqBands.isEmpty)
            XCTAssertFalse(equalizer.choices.isEmpty)
        }
    }
}
