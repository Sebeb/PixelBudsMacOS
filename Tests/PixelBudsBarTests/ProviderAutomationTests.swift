import XCTest
import HeadphoneCore
@testable import PixelBudsBar

@MainActor
final class ProviderAutomationTests: XCTestCase {
    func testAutomationResolvesCategoriesToProviderModeIdentifiers() {
        let profile = ModelProfile(id: "fixture", manufacturer: "Fixture", name: "Headset", verification: .untested,
            components: [], features: [.init(id: CommonFeature.noiseControl, name: "Noise Control", verification: .untested,
                access: .readWrite, editor: .choice, noiseModes: [
                    .init(id: "nc-20", name: "Quiet", category: "cancellation"),
                    .init(id: "ambient-10", name: "Ambient", category: "transparency"),
                    .init(id: "disabled-0", name: "Normal", category: "off")])])
        XCTAssertEqual(BudsViewModel.noiseModeID(for: .noiseCancellation, profile: profile), "nc-20")
        XCTAssertEqual(BudsViewModel.noiseModeID(for: .transparency, profile: profile), "ambient-10")
        XCTAssertEqual(BudsViewModel.noiseModeID(for: .off, profile: profile), "disabled-0")
        XCTAssertNil(BudsViewModel.noiseModeID(for: .adaptive, profile: profile))
        XCTAssertNil(BudsViewModel.noiseModeID(for: .ringBoth, profile: profile))
    }
}
