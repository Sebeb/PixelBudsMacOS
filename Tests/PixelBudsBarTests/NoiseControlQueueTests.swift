import XCTest
import MaestroIOBluetooth
@testable import PixelBudsBar

@MainActor
final class NoiseControlQueueTests: XCTestCase {
    private final class Session {}
    private let session = Session()

    func testOutOfEarChoicesCoalesceAndEitherEarFlushesOnce() async {
        for ear in [true, false] {
            var writes: [MaestroPw_AncState] = []
            var selection: MaestroPw_AncState?
            let sent = expectation(description: "latest choice applied")
            let queue = NoiseControlQueue<Session>(write: { _, state in writes.append(state) },
                selectionChanged: { selection = $0 }, succeeded: { _ in sent.fulfill() },
                failed: { _ in XCTFail("Unexpected failure") })
            queue.update(session: session, left: .outOfEar, right: .outOfEar)
            queue.select(.active)
            queue.select(.aware)
            await Task.yield()
            XCTAssertTrue(writes.isEmpty)
            XCTAssertEqual(selection, .aware)
            queue.update(session: session, left: ear ? .inEar : .outOfEar, right: ear ? .outOfEar : .inEar)
            queue.update(session: session, left: ear ? .inEar : .outOfEar, right: ear ? .outOfEar : .inEar)
            await fulfillment(of: [sent], timeout: 1)
            XCTAssertEqual(writes, [.aware])
            XCTAssertNil(selection)
        }
    }

    func testUnknownSensorsAllowAlreadyWornBudsToAcceptChoice() async {
        let sent = expectation(description: "write accepted without sensor edge")
        let queue = NoiseControlQueue<Session>(write: { _, _ in }, selectionChanged: { _ in },
            succeeded: { state in XCTAssertEqual(state, .active); sent.fulfill() },
            failed: { _ in XCTFail("Unexpected failure") })
        queue.update(session: session, left: .unknown, right: .outOfEar)
        queue.select(.active)
        await fulfillment(of: [sent], timeout: 1)
        XCTAssertNil(queue.pending)
    }

    func testUnknownSensorRejectionWaitsForEarDespiteFurtherSelections() async {
        var writes: [MaestroPw_AncState] = []
        let attempted = expectation(description: "initial attempt")
        let sent = expectation(description: "queued choice applied")
        let queue = NoiseControlQueue<Session>(write: { _, state in
            writes.append(state)
            if writes.count == 1 { attempted.fulfill(); throw RpcError.serverError(status: 9) }
        }, selectionChanged: { _ in }, succeeded: { _ in sent.fulfill() },
            failed: { _ in XCTFail("Out-of-ear rejection should be queued") })
        queue.update(session: session, left: .unknown, right: .unknown)
        queue.select(.active)
        await fulfillment(of: [attempted], timeout: 1)
        queue.select(.adaptive)
        queue.update(session: session, left: .unknown, right: .outOfEar)
        await Task.yield()
        XCTAssertEqual(writes, [.active])
        XCTAssertEqual(queue.pending, .adaptive)
        queue.update(session: session, left: .inEar, right: .outOfEar)
        await fulfillment(of: [sent], timeout: 1)
        XCTAssertEqual(writes, [.active, .adaptive])
    }

    func testWritesAreSerializedAndKeepLatestSelectionDuringOlderCompletion() async {
        var writes: [MaestroPw_AncState] = []
        var resume: CheckedContinuation<Void, Never>?
        let started = expectation(description: "first write suspended")
        let finished = expectation(description: "both writes completed")
        finished.expectedFulfillmentCount = 2
        var queue: NoiseControlQueue<Session>!
        queue = NoiseControlQueue<Session>(write: { _, state in
            writes.append(state)
            if writes.count == 1 {
                await withCheckedContinuation { resume = $0; started.fulfill() }
            }
        }, selectionChanged: { _ in }, succeeded: { state in
            if state == .active { XCTAssertEqual(queue.pending, .aware) }
            finished.fulfill()
        }, failed: { _ in XCTFail("Unexpected failure") })
        queue.update(session: session, left: .inEar, right: .outOfEar)
        queue.select(.active)
        await fulfillment(of: [started], timeout: 1)
        queue.select(.off)
        queue.select(.aware)
        XCTAssertEqual(writes, [.active])
        resume?.resume()
        await fulfillment(of: [finished], timeout: 1)
        XCTAssertEqual(writes, [.active, .aware])
        XCTAssertNil(queue.pending)
    }

    func testSessionReplacementDiscardsQueueAndIgnoresOldCompletion() async {
        var resume: CheckedContinuation<Void, Never>?
        let started = expectation(description: "old session writing")
        let oldFinished = expectation(description: "old write returned")
        let queue = NoiseControlQueue<Session>(write: { _, _ in
            await withCheckedContinuation { resume = $0; started.fulfill() }
            oldFinished.fulfill()
        }, selectionChanged: { _ in }, succeeded: { _ in XCTFail("Stale completion") },
            failed: { _ in XCTFail("Stale error") })
        queue.update(session: session, left: .inEar, right: .outOfEar)
        queue.select(.active)
        await fulfillment(of: [started], timeout: 1)
        queue.select(.aware)
        queue.update(session: Session(), left: .outOfEar, right: .outOfEar)
        XCTAssertNil(queue.pending)
        resume?.resume()
        await fulfillment(of: [oldFinished], timeout: 1)
        queue.select(.off)
        queue.reset()
        queue.update(session: session, left: .inEar, right: .inEar)
        XCTAssertNil(queue.pending)
    }

    func testRealErrorsClearPendingAndReportFailure() async {
        for status: UInt32 in [9, 12, 14] {
            let failed = expectation(description: "write failure reported")
            let queue = NoiseControlQueue<Session>(write: { _, _ in throw RpcError.serverError(status: status) },
                selectionChanged: { _ in }, succeeded: { _ in XCTFail("Unexpected success") },
                failed: { _ in failed.fulfill() })
            queue.update(session: session, left: .inEar, right: .outOfEar)
            queue.select(.active)
            await fulfillment(of: [failed], timeout: 1)
            XCTAssertNil(queue.pending)
        }
    }
}
