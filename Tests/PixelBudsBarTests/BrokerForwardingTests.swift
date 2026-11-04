import XCTest
import HeadphoneCore
import ExtensionProtocol
import BluetoothIO
@testable import PixelBudsBar

final class BrokerForwardingTests: XCTestCase {
    func testSimultaneousChannelsPreserveEveryChunkDespiteGlobalRevisionInversion() async throws {
        let toHost = Pipe(), toHelper = Pipe(), instance = UUID()
        let host = PipePeer(input: toHost.fileHandleForReading, output: toHelper.fileHandleForWriting, instanceID: instance)
        let helper = PipePeer(input: toHelper.fileHandleForReading, output: toHost.fileHandleForWriting, instanceID: instance)
        let context = SessionContext(instanceID: instance, sessionID: UUID(), deviceID: "fixture")
        await host.start(); await helper.start(); await host.setSession(context); await helper.setSession(context)
        let first = ForwardingChannel(), second = ForwardingChannel()
        let broker = BluetoothTransportBroker { _, request, _ in request.serviceID == "first" ? first : second }
        let forwarder = BrokerEventForwarder(peer: host)
        await broker.authorize(context, services: ["first", "second"], explicitlyConnect: false) { method, data, context in
            try await forwarder.send(method, data: data, context: context)
        }
        let a = try await broker.open(.init(serviceID: "first"), context: context)
        let b = try await broker.open(.init(serviceID: "second"), context: context)
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            await host.close(); await helper.close()
        }
        defer { timeout.cancel() }
        let receive = Task { () throws -> [UUID: [UInt8]] in
            var chunks: [UUID: [UInt8]] = [:]
            for try await event in helper.events where event.method == WireMethod.transportBytes {
                let bytes = try event.decode(TransportBytes.self)
                chunks[bytes.channelID, default: []].append(contentsOf: bytes.bytes)
                if chunks.values.reduce(0, { $0 + $1.count }) == 65 { break }
            }
            return chunks
        }
        // Force the ordering a shared revision counter can produce across awaited actor hops.
        try await host.sendEvent(WireMethod.transportBytes, payload: TransportBytes(channelID: a.id, bytes: Data([255])), context: context, revision: 9999)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for n in 0..<32 { first.feed(UInt8(n)) } }
            group.addTask { for n in 0..<32 { second.feed(UInt8(n)) } }
        }
        let chunks = try await receive.value
        XCTAssertEqual(chunks[a.id], [255] + Array(UInt8(0)..<32))
        XCTAssertEqual(chunks[b.id], Array(UInt8(0)..<32))
        await broker.closeSession(context); await host.close(); await helper.close()
    }
}
private final class ForwardingChannel: BrokerChannel, @unchecked Sendable {
    let inbound: AsyncStream<Data>
    private let continuation: AsyncStream<Data>.Continuation
    init() { let pair = AsyncStream<Data>.makeStream(); inbound = pair.stream; continuation = pair.continuation }
    func feed(_ byte: UInt8) { continuation.yield(Data([byte])) }
    func write(_ data: Data) async throws {}
    func close() async { continuation.finish() }
}
