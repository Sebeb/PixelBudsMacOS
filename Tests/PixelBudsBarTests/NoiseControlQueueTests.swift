import XCTest
import MaestroIOBluetooth
@testable import PixelBudsBar

@MainActor
final class NoiseControlQueueTests: XCTestCase {
    private final class Session {}
    private let session = Session()

    func testDockedChoicesCoalesceAndUndockingFlushesWithoutHeadEvents() async {
        var writes: [MaestroPw_AncState] = []
        var selection: MaestroPw_AncState?
        let sent = expectation(description: "latest choice applied")
        let queue = NoiseControlQueue<Session>(retryDelay: .milliseconds(10), write: { _, state in writes.append(state) },
            selectionChanged: { selection = $0 }, succeeded: { _ in sent.fulfill() },
            failed: { _ in XCTFail("Unexpected failure") })
        queue.update(session: session, bothInCase: true)
        queue.select(.active)
        queue.select(.aware)
        await Task.yield()
        XCTAssertTrue(writes.isEmpty)
        XCTAssertEqual(selection, .aware)
        queue.update(session: session, bothInCase: false)
        queue.update(session: session, bothInCase: false)
        await fulfillment(of: [sent], timeout: 1)
        XCTAssertEqual(writes, [.aware])
        XCTAssertNil(selection)
    }

    func testUndockedBudsCanAcceptChoiceWithoutSensorEvents() async {
        let sent = expectation(description: "write accepted without sensor edge")
        let queue = NoiseControlQueue<Session>(retryDelay: .milliseconds(10), write: { _, _ in }, selectionChanged: { _ in },
            succeeded: { state in XCTAssertEqual(state, .active); sent.fulfill() },
            failed: { _ in XCTFail("Unexpected failure") })
        queue.update(session: session, bothInCase: false)
        queue.select(.active)
        await fulfillment(of: [sent], timeout: 1)
        XCTAssertNil(queue.pending)
    }

    func testRejectedChoiceRetriesWithoutAnInEarEvent() async {
        var attempts = 0
        let sent = expectation(description: "choice applied without a sensor event")
        let queue = NoiseControlQueue<Session>(retryDelay: .milliseconds(10), write: { _, _ in
            attempts += 1
            if attempts == 1 { throw RpcError.serverError(status: 9) }
        }, selectionChanged: { _ in }, succeeded: { _ in sent.fulfill() },
            failed: { _ in XCTFail("Precondition rejection must remain queued") })
        queue.update(session: session, bothInCase: false)
        queue.select(.active)
        await fulfillment(of: [sent], timeout: 3)
        queue.reset()
    }

    func testOutOfEarTransportRejectionStaysQueuedUntilAccepted() async {
        var attempts = 0
        let sent = expectation(description: "transport rejection retried")
        let queue = NoiseControlQueue<Session>(retryDelay: .milliseconds(10), write: { _, _ in
            attempts += 1
            if attempts == 1 { throw NSError(domain: "RFCOMMTransport", code: 1) }
        }, selectionChanged: { _ in }, succeeded: { _ in sent.fulfill() },
            failed: { _ in XCTFail("Temporary transport rejection must remain queued") })
        queue.update(session: session, bothInCase: false)
        queue.select(.active)
        await fulfillment(of: [sent], timeout: 3)
        queue.reset()
    }

    func testRetriesUseLatestChoiceWithoutAdditionalTelemetry() async {
        var writes: [MaestroPw_AncState] = []
        let attempted = expectation(description: "initial attempt")
        let sent = expectation(description: "queued choice applied")
        let queue = NoiseControlQueue<Session>(retryDelay: .milliseconds(10), write: { _, state in
            writes.append(state)
            if writes.count == 1 { attempted.fulfill(); throw RpcError.serverError(status: 9) }
        }, selectionChanged: { _ in }, succeeded: { _ in sent.fulfill() },
            failed: { _ in XCTFail("Rejection should be queued") })
        queue.update(session: session, bothInCase: false)
        queue.select(.active)
        await fulfillment(of: [attempted], timeout: 1)
        queue.select(.adaptive)
        await fulfillment(of: [sent], timeout: 1)
        XCTAssertEqual(writes, [.active, .adaptive])
        XCTAssertNil(queue.pending)
    }

    func testRedockingPausesRetryAndDisconnectCancelsIt() async throws {
        var attempts = 0
        let attempted = expectation(description: "initial attempt")
        let queue = NoiseControlQueue<Session>(retryDelay: .milliseconds(10), write: { _, _ in
            attempts += 1
            attempted.fulfill()
            throw RpcError.serverError(status: 9)
        }, selectionChanged: { _ in }, succeeded: { _ in XCTFail("Unexpected success") },
            failed: { _ in XCTFail("Rejection should remain queued") })
        queue.update(session: session, bothInCase: false)
        queue.select(.active)
        await fulfillment(of: [attempted], timeout: 1)
        queue.update(session: session, bothInCase: true)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(queue.pending, .active)
        queue.update(session: session, bothInCase: false)
        queue.reset()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(attempts, 1)
        XCTAssertNil(queue.pending)
    }

    func testWritesAreSerializedAndKeepLatestSelectionDuringOlderCompletion() async {
        var writes: [MaestroPw_AncState] = []
        var resume: CheckedContinuation<Void, Never>?
        let started = expectation(description: "first write suspended")
        let finished = expectation(description: "both writes completed")
        finished.expectedFulfillmentCount = 2
        var queue: NoiseControlQueue<Session>!
        queue = NoiseControlQueue<Session>(retryDelay: .milliseconds(10), write: { _, state in
            writes.append(state)
            if writes.count == 1 {
                await withCheckedContinuation { resume = $0; started.fulfill() }
            }
        }, selectionChanged: { _ in }, succeeded: { state in
            if state == .active { XCTAssertEqual(queue.pending, .aware) }
            finished.fulfill()
        }, failed: { _ in XCTFail("Unexpected failure") })
        queue.update(session: session, bothInCase: false)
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
        let queue = NoiseControlQueue<Session>(retryDelay: .milliseconds(10), write: { _, _ in
            await withCheckedContinuation { resume = $0; started.fulfill() }
            oldFinished.fulfill()
        }, selectionChanged: { _ in }, succeeded: { _ in XCTFail("Stale completion") },
            failed: { _ in XCTFail("Stale error") })
        queue.update(session: session, bothInCase: false)
        queue.select(.active)
        await fulfillment(of: [started], timeout: 1)
        queue.select(.aware)
        queue.update(session: Session(), bothInCase: true)
        XCTAssertNil(queue.pending)
        resume?.resume()
        await fulfillment(of: [oldFinished], timeout: 1)
        queue.select(.off)
        queue.reset()
        queue.update(session: session, bothInCase: false)
        XCTAssertNil(queue.pending)
    }

    func testRealErrorsClearPendingAndReportFailure() async {
        for status: UInt32 in [12, 3] {
            let failed = expectation(description: "write failure reported")
            let queue = NoiseControlQueue<Session>(retryDelay: .milliseconds(10), write: { _, _ in throw RpcError.serverError(status: status) },
                selectionChanged: { _ in }, succeeded: { _ in XCTFail("Unexpected success") },
                failed: { _ in failed.fulfill() })
            queue.update(session: session, bothInCase: false)
            queue.select(.active)
            await fulfillment(of: [failed], timeout: 1)
            XCTAssertNil(queue.pending)
        }
    }
}
