import XCTest
@testable import PixelBudsBar

final class GFPSRingingTests: XCTestCase {
    private func frame(_ payload: [UInt8]) -> Data { frame(4, 1, payload) }

    private func frame(_ group: UInt8, _ code: UInt8, _ payload: [UInt8]) -> Data {
        GFPSFrame(group: group, code: code, payload: Data(payload)).encoded
    }

    func testDecoderPreservesSplitAndCoalescedFrames() {
        var decoder = GFPSFrameDecoder()
        let first = frame([2, 60])
        let second = frame(0xff, 1, [4, 1, 2])
        XCTAssertTrue(decoder.append(first.prefix(3)).isEmpty)
        XCTAssertEqual(decoder.append(first.dropFirst(3) + second), [
            GFPSFrame(group: 4, code: 1, payload: Data([2, 60])),
            GFPSFrame(group: 0xff, code: 1, payload: Data([4, 1, 2]))
        ])
    }

    func testWriteWaitsForAcknowledgementAndUsesDeviceState() async throws {
        let wire = AsyncStream<Data>.makeStream()
        let ringing = GFPSRinging { wire.continuation.yield($0) }
        var sent = wire.stream.makeAsyncIterator()
        var states = ringing.states.makeAsyncIterator()
        let command = Task { try await ringing.ring(2) }
        let outbound = await sent.next()
        XCTAssertEqual(outbound, frame([2, 60]))
        // An unrelated ACK cannot complete the request or create ring feedback.
        await ringing.receive(frame(0xff, 1, [3, 1, 2]))
        await ringing.receive(frame(0xff, 1, [4, 1, 1, 60]))
        try await command.value
        let state = await states.next()
        XCTAssertEqual(state!, 1)
        await ringing.close()
    }

    func testBareAckConfirmsAcceptedTargetAndStop() async throws {
        let wire = AsyncStream<Data>.makeStream()
        let ringing = GFPSRinging { wire.continuation.yield($0) }
        var sent = wire.stream.makeAsyncIterator()
        var states = ringing.states.makeAsyncIterator()
        for target: UInt8 in [2, 0] {
            let command = Task { try await ringing.ring(target) }
            _ = await sent.next()
            await ringing.receive(frame(0xff, 1, [4, 1]))
            try await command.value
            let state = await states.next()
            XCTAssertEqual(state!, target)
        }
        await ringing.close()
    }

    func testNewerRemoteReportWinsOverBareAck() async throws {
        let wire = AsyncStream<Data>.makeStream()
        let ringing = GFPSRinging { wire.continuation.yield($0) }
        var sent = wire.stream.makeAsyncIterator()
        var states = ringing.states.makeAsyncIterator()
        let command = Task { try await ringing.ring(2) }
        _ = await sent.next()
        await ringing.receive(frame([0]))
        _ = await sent.next()
        await ringing.receive(frame(0xff, 1, [4, 1]))
        try await command.value
        await ringing.close()
        let stopped = await states.next()
        XCTAssertEqual(stopped!, 0)
        let closed = await states.next()
        XCTAssertNil(closed!)
        let ended = await states.next()
        XCTAssertNil(ended as Any?)
    }

    func testRemoteStartAndGestureStopAreAcknowledged() async {
        let wire = AsyncStream<Data>.makeStream()
        let ringing = GFPSRinging { wire.continuation.yield($0) }
        var sent = wire.stream.makeAsyncIterator()
        var states = ringing.states.makeAsyncIterator()
        for mask: UInt8 in [3, 0] {
            await ringing.receive(frame([mask]))
            let state = await states.next()
            XCTAssertEqual(state!, mask)
            let acknowledgement = await sent.next()
            XCTAssertEqual(acknowledgement, frame(0xff, 1, [4, 1, mask]))
        }
        await ringing.close()
    }

    func testRejectionPreservesCanonicalStateAndAllowsStopRetry() async throws {
        let wire = AsyncStream<Data>.makeStream()
        let ringing = GFPSRinging { wire.continuation.yield($0) }
        var sent = wire.stream.makeAsyncIterator()
        var states = ringing.states.makeAsyncIterator()
        let start = Task { try await ringing.ring(2) }
        _ = await sent.next()
        await ringing.receive(frame(0xff, 2, [1, 4, 1, 1]))
        do { try await start.value; XCTFail("NAK must fail") }
        catch { XCTAssertEqual(error as? GFPSRinging.Failure, .rejected(1)) }
        let canonical = await states.next()
        XCTAssertEqual(canonical!, 1)
        let stop = Task { try await ringing.ring(0) }
        let outbound = await sent.next()
        XCTAssertEqual(outbound, frame([0]))
        await ringing.receive(frame(0xff, 1, [4, 1, 0]))
        try await stop.value
        let stopped = await states.next()
        XCTAssertEqual(stopped!, 0)
        await ringing.close()
    }

    func testTimeoutRetiresChannelAndLateAckCannotStartRinging() async {
        let ringing = GFPSRinging(acknowledgementDuration: .milliseconds(10)) { _ in }
        var states = ringing.states.makeAsyncIterator()
        do { try await ringing.ring(2); XCTFail("No ACK must fail") }
        catch { XCTAssertEqual(error as? GFPSRinging.Failure, .unacknowledged) }
        let cleared = await states.next()
        XCTAssertNotNil(cleared as Any?)
        XCTAssertNil(cleared!)
        await ringing.receive(frame(0xff, 1, [4, 1, 2]))
        let ended = await states.next()
        XCTAssertNil(ended as Any?)
        do { try await ringing.ring(0); XCTFail("Late ACK channel must stay closed") }
        catch { XCTAssertEqual(error as? GFPSRinging.Failure, .closed) }
    }

    func testReportedTimeoutClearsRinging() async {
        let ringing = GFPSRinging { _ in }
        var states = ringing.states.makeAsyncIterator()
        await ringing.receive(frame([2, 1]))
        let started = await states.next()
        XCTAssertEqual(started!, 2)
        let stopped = await states.next()
        XCTAssertEqual(stopped!, 0)
        await ringing.close()
    }

    func testCloseAndCancellationReleasePendingCommands() async {
        for cancel in [false, true] {
            let wire = AsyncStream<Data>.makeStream()
            let ringing = GFPSRinging { wire.continuation.yield($0) }
            var sent = wire.stream.makeAsyncIterator()
            let command = Task { try await ringing.ring(2) }
            _ = await sent.next()
            if cancel { command.cancel() } else { await ringing.close() }
            do { try await command.value; XCTFail("Pending command must fail") }
            catch {
                if cancel { XCTAssertTrue(error is CancellationError) }
                else { XCTAssertEqual(error as? GFPSRinging.Failure, .closed) }
            }
        }
    }

    func testTransportFailureReleasesPendingCommand() async {
        let ringing = GFPSRinging { _ in throw GFPSRinging.Failure.closed }
        do { try await ringing.ring(2); XCTFail("Write must fail") }
        catch { XCTAssertEqual(error as? GFPSRinging.Failure, .closed) }
    }
}
