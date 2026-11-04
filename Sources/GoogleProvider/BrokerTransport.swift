import Foundation
import Maestro
import ManufacturerSDK
import ExtensionProtocol

/// The peer has one event consumer. Channels subscribe here before open returns.
actor BrokerTransport {
    private let client: ExtensionClient
    private var streams: [UUID: AsyncStream<Data>.Continuation] = [:]
    private var early: [UUID: [Data]] = [:]
    private var lost: Set<UUID> = []
    private var reader: Task<Void, Never>?
    init(client: ExtensionClient) { self.client = client }
    func start() {
        reader = Task {
            do { for try await event in client.peer.events {
                guard event.context == client.context else { continue }
                if event.method == WireMethod.transportBytes, let data = try? event.decode(TransportBytes.self) {
                    receive(data)
                } else if event.method == WireMethod.transportLost, let channel = try? event.decode(TransportChannel.self) {
                    finish(channel.id)
                }
            }
            } catch {}
            finishAll()
        }
    }
    func open(_ service: String, optional: Bool = false) async throws -> (TransportChannel, MaestroTransport) {
        let channel = try await client.openTransport(serviceID: service, optional: optional)
        let stream = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(128))
        streams[channel.id] = stream.continuation
        for data in early.removeValue(forKey: channel.id) ?? [] { stream.continuation.yield(data) }
        if lost.contains(channel.id) { stream.continuation.finish() }
        let client = client
        return (channel, MaestroTransport(send: { try await client.write(channelID: channel.id, bytes: $0) }, inbound: stream.stream))
    }
    private func receive(_ data: TransportBytes) {
        if let stream = streams[data.channelID] {
            if case .dropped = stream.yield(data.bytes) { overflow(data.channelID) }
        }
        else if !lost.contains(data.channelID), (early[data.channelID]?.count ?? 0) < 128 {
            early[data.channelID, default: []].append(data.bytes)
        } else if !lost.contains(data.channelID) { overflow(data.channelID) }
    }
    private func overflow(_ id: UUID) {
        finish(id)
        Task { try? await client.closeTransport(TransportChannel(id: id)) }
    }
    private func finish(_ id: UUID) {
        lost.insert(id)
        streams.removeValue(forKey: id)?.finish()
        early.removeValue(forKey: id)
    }
    private func finishAll() {
        for stream in streams.values { stream.finish() }
        streams.removeAll(); early.removeAll()
    }
    func close() async {
        reader?.cancel(); reader = nil
        let channels = Array(streams.keys)
        finishAll()
        for id in channels { try? await client.closeTransport(TransportChannel(id: id)) }
    }
}
