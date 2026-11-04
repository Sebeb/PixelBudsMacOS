import Foundation
import IOKit
import HeadphoneCore
import XCTest
@testable import PixelBudsBar

final class SessionHeartbeatTests: XCTestCase {
    private var underrun: NSError { NSError(domain: "RFCOMMTransport", code: Int(kIOReturnUnderrun)) }

    func testTransientUnderrunDoesNotEndSessionAndSuccessResetsBudget() async throws {
        var heartbeat = SessionHeartbeat()
        for _ in 0..<4 {
            try await heartbeat.check { throw underrun }
            XCTAssertEqual(heartbeat.consecutiveFailures, 1)
            try await heartbeat.check { throw underrun }
            XCTAssertEqual(heartbeat.consecutiveFailures, 2)
            try await heartbeat.check {}
            XCTAssertEqual(heartbeat.consecutiveFailures, 0)
        }
    }

    func testPersistentUnderrunsStillRebuildWedgedControlChannel() async throws {
        var heartbeat = SessionHeartbeat()
        try await heartbeat.check { throw underrun }
        try await heartbeat.check { throw underrun }
        do {
            try await heartbeat.check { throw underrun }
            XCTFail("Persistent failures must still trigger recovery")
        } catch {
            XCTAssertEqual((error as NSError).code, Int(kIOReturnUnderrun))
        }
        XCTAssertEqual(heartbeat.consecutiveFailures, 3)
    }

    func testClosureTimeoutAndCancellationStillEndHeartbeatImmediately() async {
        let failures: [Error] = [ProviderCommandError(description: "Closed"),
            NSError(domain: "RFCOMMTransport", code: Int(kIOReturnTimeout)), CancellationError()]
        for failure in failures {
            var heartbeat = SessionHeartbeat()
            do {
                try await heartbeat.check { throw failure }
                XCTFail("Nontransient failures must propagate")
            } catch {
                XCTAssertEqual(heartbeat.consecutiveFailures, 0)
            }
        }
    }
}
