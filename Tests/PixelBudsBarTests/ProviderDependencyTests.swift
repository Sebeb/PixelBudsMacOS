import XCTest
import HeadphoneCore
@testable import PixelBudsBar

final class ProviderDependencyTests: XCTestCase {
    func testGenericDependenciesRequireAvailableKnownEnabledState() {
        let dependency = FeatureDescriptor(id: "vendor.switch", name: "Touch", verification: .experimental, access: .readWrite, editor: .toggle)
        let control = FeatureDescriptor(id: "vendor.gestures", name: "Gestures", verification: .experimental, access: .readWrite, editor: .assignments, requiresFeatures: [dependency.id])
        var snapshot = DeviceSnapshot(context: .init(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture"),
            profile: .init(id: "fixture", manufacturer: "Any", name: "Fixture", verification: .experimental, components: [], features: [dependency, control]), revision: 1,
            features: [.init(id: dependency.id, value: .boolean(false), availability: .ready)])
        XCTAssertNotNil(NativeFeatureDependencies.blockingReason(for: control, snapshot: snapshot))
        snapshot.features[0].value = .boolean(true)
        XCTAssertNil(NativeFeatureDependencies.blockingReason(for: control, snapshot: snapshot))
        snapshot.features[0].availability = .blocked(reason: "Unavailable")
        XCTAssertNotNil(NativeFeatureDependencies.blockingReason(for: control, snapshot: snapshot))
        snapshot.features[0] = .init(id: dependency.id, value: .choice("ambient"), availability: .ready)
        XCTAssertNil(NativeFeatureDependencies.blockingReason(for: control, snapshot: snapshot), "Nonboolean dependencies require readiness, not vendor-specific mode checks")
        snapshot.profile.features[0].verification = .unsupported
        XCTAssertNotNil(NativeFeatureDependencies.blockingReason(for: control, snapshot: snapshot))
    }
}
