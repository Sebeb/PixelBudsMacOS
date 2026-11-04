import XCTest
import SwiftProtobuf
@testable import Maestro

/// Integration test using an in-memory transport: drives a full unary
/// request/response cycle through HDLC encode → fake transport → HDLC decode
/// → RpcPacket parsing → continuation resumption.
final class RpcConnectionTests: XCTestCase {

    func testUnaryRoundTripThroughMockTransport() async throws {
        let mock = MockTransport()
        let conn = RpcConnection(transport: mock.transport)
        await conn.start()

        let path = RpcPath("maestro_pw.Maestro/GetSoftwareInfo")
        let channel: UInt32 = 19

        let unaryTask = Task<Data, Error> {
            try await conn.unary(channel: channel, path: path, request: Google_Protobuf_Empty())
        }

        // Wait for the request to be sent on the wire.
        let outboundBytes = try await mock.waitForOutbound()
        let outboundFrame = try decodeOneHDLCFrame(outboundBytes)
        let outboundPacket = try Pw_Rpc_Packet_RpcPacket(serializedBytes: outboundFrame.data)
        XCTAssertEqual(outboundPacket.type, .request)
        XCTAssertEqual(outboundPacket.channelID, channel)
        XCTAssertEqual(outboundPacket.serviceID, path.serviceHash)
        XCTAssertEqual(outboundPacket.methodID, path.methodHash)
        XCTAssertGreaterThan(outboundPacket.callID, 0)
        XCTAssertEqual(outboundFrame.address, MaestroChannel.address(for: channel)?.value)

        // Build a fake server RESPONSE referencing the same call_id.
        var fakeSoftwareInfo = MaestroPw_SoftwareInfo()
        var fwInfo = MaestroPw_FirmwareInfo()
        var fwVersion = MaestroPw_FirmwareVersion()
        fwVersion.versionString = "test_fw_1.0"
        fwInfo.left = fwVersion
        fwInfo.right = fwVersion
        fakeSoftwareInfo.firmware = fwInfo

        var response = Pw_Rpc_Packet_RpcPacket()
        response.type = .response
        response.channelID = channel
        response.serviceID = outboundPacket.serviceID
        response.methodID = outboundPacket.methodID
        response.callID = outboundPacket.callID
        response.status = 0
        response.payload = try fakeSoftwareInfo.serializedData()

        let responseFrame = HDLCFrame(
            address: MaestroChannel.address(for: channel)!.value,
            control: HDLCConsts.unnumberedControl,
            data: try response.serializedData()
        )
        mock.feedInbound(HDLCEncoder.encode(responseFrame))

        let payload = try await unaryTask.value
        let info = try MaestroPw_SoftwareInfo(serializedBytes: payload)
        XCTAssertEqual(info.firmware.left.versionString, "test_fw_1.0")
        await conn.stop()
    }

    func testServerStreamYieldsMultipleMessagesThenFinishes() async throws {
        let mock = MockTransport()
        let conn = RpcConnection(transport: mock.transport)
        await conn.start()

        let path = RpcPath("maestro_pw.Maestro/SubscribeRuntimeInfo")
        let channel: UInt32 = 21

        let stream = try await conn.serverStream(
            channel: channel,
            path: path,
            request: Google_Protobuf_Empty()
        )

        let outbound = try await mock.waitForOutbound()
        let outboundFrame = try decodeOneHDLCFrame(outbound)
        let outboundPacket = try Pw_Rpc_Packet_RpcPacket(serializedBytes: outboundFrame.data)

        // Feed three SERVER_STREAM packets.
        for level in [50, 60, 70] as [Int32] {
            var rt = MaestroPw_RuntimeInfo()
            var bi = MaestroPw_BatteryInfo()
            var lb = MaestroPw_DeviceBatteryInfo()
            lb.level = level
            bi.left = lb
            rt.batteryInfo = bi

            var pkt = Pw_Rpc_Packet_RpcPacket()
            pkt.type = .serverStream
            pkt.channelID = channel
            pkt.serviceID = outboundPacket.serviceID
            pkt.methodID = outboundPacket.methodID
            pkt.callID = outboundPacket.callID
            pkt.payload = try rt.serializedData()

            mock.feedInbound(HDLCEncoder.encode(HDLCFrame(
                address: MaestroChannel.address(for: channel)!.value,
                control: HDLCConsts.unnumberedControl,
                data: try pkt.serializedData()
            )))
        }

        // Final RESPONSE with status=0 closes the stream.
        var final = Pw_Rpc_Packet_RpcPacket()
        final.type = .response
        final.channelID = channel
        final.serviceID = outboundPacket.serviceID
        final.methodID = outboundPacket.methodID
        final.callID = outboundPacket.callID
        final.status = 0
        mock.feedInbound(HDLCEncoder.encode(HDLCFrame(
            address: MaestroChannel.address(for: channel)!.value,
            control: HDLCConsts.unnumberedControl,
            data: try final.serializedData()
        )))

        var received: [Int32] = []
        for try await chunk in stream {
            let rt = try MaestroPw_RuntimeInfo(serializedBytes: chunk)
            received.append(rt.batteryInfo.left.level)
        }
        XCTAssertEqual(received, [50, 60, 70])
        await conn.stop()
    }

    func testUnaryRegistersWaiterBeforeBrokerWriteCompletes() async throws {
        let inbound = AsyncStream<Data>.makeStream()
        let transport = MaestroTransport(send: { data in
            var request: Pw_Rpc_Packet_RpcPacket?
            HDLCDecoder().process(data, onFrame: { request = try? Pw_Rpc_Packet_RpcPacket(serializedBytes: $0.data) }, onError: { _ in })
            var response = try XCTUnwrap(request)
            response.type = .response
            response.payload = Data([0x08, 0x01])
            inbound.continuation.yield(HDLCEncoder.encode(HDLCFrame(
                address: MaestroChannel.address(for: response.channelID)!.value,
                control: HDLCConsts.unnumberedControl, data: try response.serializedData())))
            try await Task.sleep(for: .milliseconds(30))
        }, inbound: inbound.stream)
        let connection = RpcConnection(transport: transport)
        await connection.start()
        let timeout = Task { try? await Task.sleep(for: .seconds(1)); await connection.stop() }
        defer { timeout.cancel() }
        let result = try await connection.unary(channel: 19, path: RpcPath("maestro_pw.Maestro/GetSoftwareInfo"), request: Google_Protobuf_Empty())
        XCTAssertEqual(result, Data([0x08, 0x01]))
        await connection.stop()
    }

    func testQueuedSendsKeepRegistrationOrderAndSkipCancelledCall() async throws {
        let inbound = AsyncStream<Data>.makeStream()
        let wire = OrderedWire(inbound: inbound.continuation)
        let connection = RpcConnection(transport: .init(send: { try await wire.send($0) }, inbound: inbound.stream))
        await connection.start()
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            await wire.release(); await connection.stop()
        }
        defer { timeout.cancel() }
        let first = Task { try await connection.unary(channel: 19, path: RpcPath("test/First"), request: Google_Protobuf_Empty()) }
        // The fake responds immediately, but deliberately keeps the first send suspended.
        _ = try await first.value
        let cancelled = Task { try await connection.unary(channel: 19, path: RpcPath("test/Cancelled"), request: Google_Protobuf_Empty()) }
        for _ in 0..<100 where await connection.queuedRequestCount != 1 { try await Task.sleep(for: .milliseconds(1)) }
        let last = Task { try await connection.unary(channel: 19, path: RpcPath("test/Last"), request: Google_Protobuf_Empty()) }
        for _ in 0..<100 where await connection.queuedRequestCount != 2 { try await Task.sleep(for: .milliseconds(1)) }
        let queued = await connection.queuedRequestCount
        XCTAssertEqual(queued, 2)
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Cancelled waiter") } catch { XCTAssertTrue(error is CancellationError) }
        let before = await wire.calls
        XCTAssertEqual(before.count, 1, "Later sends must not overlap the suspended write")
        await wire.release()
        _ = try await last.value
        let sent = await wire.calls
        XCTAssertEqual(sent.map(\.methodID), [RpcPath("test/First").methodHash, RpcPath("test/Last").methodHash])
        XCTAssertEqual(sent[1].callID, sent[0].callID + 2)
        await connection.stop()
    }

    // MARK: - Helpers

    private func decodeOneHDLCFrame(_ data: Data) throws -> HDLCFrame {
        let decoder = HDLCDecoder()
        var frame: HDLCFrame?
        var error: HDLCDecoder.DecodeError?
        decoder.process(data, onFrame: { frame = $0 }, onError: { error = $0 })
        if let error { throw error }
        return try XCTUnwrap(frame)
    }
}

private final class MockTransport: @unchecked Sendable {
    let transport: MaestroTransport

    private let inboundContinuation: AsyncStream<Data>.Continuation
    private let outboundContinuation: AsyncStream<Data>.Continuation
    private let outboundStream: AsyncStream<Data>
    private var outboundIterator: AsyncStream<Data>.AsyncIterator

    init() {
        var inCont: AsyncStream<Data>.Continuation!
        let inStream = AsyncStream<Data> { c in inCont = c }
        self.inboundContinuation = inCont

        var outCont: AsyncStream<Data>.Continuation!
        self.outboundStream = AsyncStream<Data> { c in outCont = c }
        self.outboundContinuation = outCont
        self.outboundIterator = outboundStream.makeAsyncIterator()

        let sendCont = outboundContinuation
        self.transport = MaestroTransport(
            send: { data in sendCont.yield(data) },
            inbound: inStream
        )
    }

    func feedInbound(_ data: Data) {
        inboundContinuation.yield(data)
    }

    func waitForOutbound(timeout: TimeInterval = 2.0) async throws -> Data {
        try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                if let next = await self.outboundIterator.next() {
                    return next
                }
                throw NSError(domain: "MockTransport", code: 1, userInfo: nil)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw NSError(domain: "MockTransport", code: 2, userInfo: [NSLocalizedDescriptionKey: "timeout waiting for outbound"])
            }
            defer { group.cancelAll() }
            let first = try await group.next()!
            return first
        }
    }
}

private actor OrderedWire {
    let inbound: AsyncStream<Data>.Continuation
    var calls: [Pw_Rpc_Packet_RpcPacket] = []
    var gate: CheckedContinuation<Void, Never>?
    init(inbound: AsyncStream<Data>.Continuation) { self.inbound = inbound }
    func send(_ data: Data) async throws {
        var packet: Pw_Rpc_Packet_RpcPacket?
        HDLCDecoder().process(data, onFrame: { packet = try? Pw_Rpc_Packet_RpcPacket(serializedBytes: $0.data) }, onError: { _ in })
        var response = try XCTUnwrap(packet)
        calls.append(response)
        response.type = .response; response.payload = Data()
        inbound.yield(HDLCEncoder.encode(HDLCFrame(address: MaestroChannel.address(for: response.channelID)!.value,
            control: HDLCConsts.unnumberedControl, data: try response.serializedData())))
        if calls.count == 1 { await withCheckedContinuation { gate = $0 } }
    }
    func release() { gate?.resume(); gate = nil }
}
