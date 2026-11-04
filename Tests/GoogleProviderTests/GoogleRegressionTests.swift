import XCTest
import HeadphoneCore
import ExtensionProtocol
import Maestro
@testable import GoogleProvider

final class GoogleRegressionTests: XCTestCase {
    func testGestureUnknownSideIsPreservedAndCannotBeInvented() throws {
        var raw = MaestroPw_GestureControl()
        raw.left.type.value = .actionTargetAncControl
        raw.right.type.value = .UNRECOGNIZED(999)
        let updated = try GoogleGestures.updating(["left": "assistant", "right": "firmware:999"], current: raw)
        XCTAssertEqual(updated.right, raw.right)
        XCTAssertEqual(updated.left.type.value, .actionTargetAssistantQuery)
        XCTAssertThrowsError(try GoogleGestures.updating(["left": "assistant", "right": "firmware:998"], current: raw))
    }
    func testGestureAndCycleAvailabilityTracksValuesWithoutLosingKnownValues() {
        var snapshot = DeviceSnapshot(context: .init(instanceID: UUID(), sessionID: UUID(), deviceID: "test"),
            profile: GoogleProfiles.profile(secondGeneration: false), revision: 1,
            features: [.init(id: CommonFeature.touchControls, value: .boolean(false), availability: .ready),
                       .init(id: CommonFeature.gestures, value: .assignments(["left": "assistant", "right": "assistant"]), availability: .ready),
                       .init(id: CommonFeature.noiseCycle, value: .choices(["off", "cancellation"]), availability: .ready)])
        GoogleFeatureAvailability.apply(to: &snapshot)
        guard case .blocked = snapshot.features[1].availability else { return XCTFail("Touch disabled") }
        XCTAssertEqual(snapshot.features[2].value, .choices(["off", "cancellation"]))
        snapshot.features[0].value = .boolean(true)
        GoogleFeatureAvailability.apply(to: &snapshot)
        XCTAssertEqual(snapshot.features[1].availability, .ready)
        guard case .blocked = snapshot.features[2].availability else { return XCTFail("No noise hold assigned") }
        snapshot.features[1].value = .assignments(["left": "noiseControl", "right": "assistant"])
        GoogleFeatureAvailability.apply(to: &snapshot)
        XCTAssertEqual(snapshot.features[2].availability, .ready)
        XCTAssertEqual(snapshot.profile.features.first { $0.id == CommonFeature.gestures }?.requiresFeatures, [CommonFeature.touchControls])
        XCTAssertFalse(snapshot.profile.features.contains { $0.id == GoogleProfiles.id + ".ringingComponents" })
    }
    func testHydrationCoalescesRequestsAndOldStopCannotAffectNewSession() async throws {
        let oldWork = HydrationWork()
        let old = GoogleHydration { await oldWork.run() }
        await old.request()
        for _ in 0..<100 where await oldWork.count == 0 { await Task.yield() }
        for _ in 0..<100 { await old.request() }
        await oldWork.release()
        for _ in 0..<100 where await oldWork.count < 2 { try await Task.sleep(for: .milliseconds(1)) }
        let coalesced = await oldWork.count
        XCTAssertEqual(coalesced, 2)
        let stopping = Task { await old.stop() }
        let newWork = HydrationWork()
        let new = GoogleHydration { await newWork.run() }
        await new.request()
        for _ in 0..<100 where await newWork.count == 0 { try await Task.sleep(for: .milliseconds(1)) }
        await oldWork.release()
        await stopping.value
        let newCount = await newWork.count
        XCTAssertEqual(newCount, 1)
        await new.request()
        await newWork.release()
        for _ in 0..<100 where await newWork.count < 2 { try await Task.sleep(for: .milliseconds(1)) }
        let second = await newWork.count
        XCTAssertEqual(second, 2)
        let stopNew = Task { await new.stop() }
        await newWork.release()
        await stopNew.value
    }
}
private actor HydrationWork {
    var count = 0
    private var waiter: CheckedContinuation<Void, Never>?
    func run() async { count += 1; await withCheckedContinuation { waiter = $0 } }
    func release() { waiter?.resume(); waiter = nil }
}
