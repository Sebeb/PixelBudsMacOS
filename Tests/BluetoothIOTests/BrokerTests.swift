import XCTest
import IOKit
import HeadphoneCore
import ExtensionProtocol
@testable import BluetoothIO

final class BrokerTests: XCTestCase {
    func testPlatformUnderrunSurvivesBrokerAndPipeRoundTrip() async throws {
        let context = SessionContext(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture")
        let broker = BluetoothTransportBroker { _, _, _ in UnderrunChannel() }
        await broker.authorize(context, services: ["service"], explicitlyConnect: false) { _, _, _ in }
        let channel = try await broker.open(.init(serviceID: "service"), context: context)
        let toHost = Pipe(), toHelper = Pipe()
        let host = PipePeer(input: toHost.fileHandleForReading, output: toHelper.fileHandleForWriting, instanceID: context.instanceID)
        let helper = PipePeer(input: toHelper.fileHandleForReading, output: toHost.fileHandleForWriting, instanceID: context.instanceID)
        await host.setSession(context); await helper.setSession(context)
        await host.start { envelope in
            try await broker.write(envelope.decode(TransportBytes.self), context: context)
            return Data()
        }
        await helper.start()
        do {
            let _: TransportChannel = try await helper.request(WireMethod.transportWrite,
                payload: TransportBytes(channelID: channel.id, bytes: Data([1])), context: context,
                timeout: 2, response: TransportChannel.self)
            XCTFail("Expected typed underrun")
        } catch { XCTAssertEqual(error as? IPCError, .transportUnderrun) }
        await broker.closeSession(context); await host.close(); await helper.close()
    }
    func testDeclaredServicesAndSingleExplicitPermissionAndSessionFence() async throws {
        let calls = Calls()
        let broker = BluetoothTransportBroker { device, service, proactive in
            await calls.record(proactive)
            return FakeChannel()
        }
        let a = SessionContext(instanceID: UUID(), sessionID: UUID(), deviceID: "A")
        await broker.authorize(a, services: ["service"], explicitlyConnect: true) { _, _, _ in }
        do { _ = try await broker.open(.init(serviceID: "undeclared"), context: a); XCTFail() } catch {}
        let first = try await broker.open(.init(serviceID: "service"), context: a)
        _ = try await broker.open(.init(serviceID: "service"), context: a)
        let permissions = await calls.values
        XCTAssertEqual(permissions, [true, false])
        let b = SessionContext(instanceID: a.instanceID, sessionID: UUID(), deviceID: "B")
        await broker.authorize(b, services: ["service"], explicitlyConnect: false) { _, _, _ in }
        do { try await broker.write(.init(channelID: first.id, bytes: Data([1])), context: a); XCTFail() } catch {}
        do { _ = try await broker.open(.init(serviceID: "service"), context: a); XCTFail() } catch {}
        await broker.closeSession(b)
    }
    func testReplacementDuringOpenClosesOldChannelAndRejectsABA() async throws {
        let channel = FakeChannel()
        let broker = BluetoothTransportBroker { _, _, _ in
            try await Task.sleep(for: .milliseconds(80))
            return channel
        }
        let firstA = SessionContext(instanceID: UUID(), sessionID: UUID(), deviceID: "A")
        await broker.authorize(firstA, services: ["service"], explicitlyConnect: false) { _, _, _ in }
        let opening = Task { try await broker.open(.init(serviceID: "service"), context: firstA) }
        try await Task.sleep(for: .milliseconds(10))
        let newA = SessionContext(instanceID: firstA.instanceID, sessionID: UUID(), deviceID: "A")
        await broker.authorize(newA, services: ["service"], explicitlyConnect: false) { _, _, _ in }
        do { _ = try await opening.value; XCTFail("Old A must not become current A") } catch {}
        XCTAssertTrue(channel.isClosed)
        await broker.closeSession(newA)
    }
    func testBytesAndLossReachOnlyAuthorizedSession() async throws {
        let channel = FakeChannel()
        let events = Events()
        let broker = BluetoothTransportBroker { _, _, _ in channel }
        let context = SessionContext(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture")
        await broker.authorize(context, services: ["service"], explicitlyConnect: false) { method, data, context in
            await events.record(method)
        }
        _ = try await broker.open(.init(serviceID: "service"), context: context)
        channel.continuation.yield(Data([1,2,3]))
        channel.continuation.finish()
        for _ in 0..<50 {
            if await events.values.count == 2 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let methods = await events.values
        XCTAssertEqual(methods, [WireMethod.transportBytes, WireMethod.transportLost])
        await broker.closeSession(context)
    }
}
private actor Calls {
    var values: [Bool] = []
    func record(_ value: Bool) { values.append(value) }
}
private actor Events {
    var values: [String] = []
    func record(_ value: String) { values.append(value) }
}
private final class FakeChannel: BrokerChannel, @unchecked Sendable {
    let inbound: AsyncStream<Data>
    let continuation: AsyncStream<Data>.Continuation
    private let lock = NSLock()
    private var closed = false
    var isClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }
    init() { let stream = AsyncStream<Data>.makeStream(); inbound = stream.stream; continuation = stream.continuation }
    func write(_ data: Data) async throws {}
    func close() async { markClosed(); continuation.finish() }
    private func markClosed() { lock.lock(); closed = true; lock.unlock() }
}

private final class UnderrunChannel: BrokerChannel, @unchecked Sendable {
    let inbound: AsyncStream<Data>
    private let continuation: AsyncStream<Data>.Continuation
    init() { let pair = AsyncStream<Data>.makeStream(); inbound = pair.stream; continuation = pair.continuation }
    func write(_ data: Data) async throws {
        throw NSError(domain: "RFCOMMTransport", code: Int(kIOReturnUnderrun))
    }
    func close() async { continuation.finish() }
}
