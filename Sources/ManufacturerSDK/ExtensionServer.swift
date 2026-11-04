import Foundation
import Darwin
import HeadphoneCore
import ExtensionProtocol

public protocol ManufacturerProvider: Sendable {
    func open(_ request: OpenSession, client: ExtensionClient) async throws -> DeviceSnapshot
    func command(_ operation: DeviceOperation, context: SessionContext) async throws -> CommandResult
    func close(_ context: SessionContext) async
}

/// The provider never receives platform Bluetooth objects or active-connect permission.
public struct ExtensionClient: Sendable {
    public let peer: PipePeer
    public let context: SessionContext
    public init(peer: PipePeer, context: SessionContext) { self.peer = peer; self.context = context }
    public func openTransport(serviceID: String, optional: Bool = false) async throws -> TransportChannel {
        try await peer.request(WireMethod.transportOpen, payload: TransportOpen(serviceID: serviceID, optional: optional),
                               context: context, response: TransportChannel.self)
    }
    public func write(channelID: UUID, bytes: Data) async throws {
        let _: Empty = try await peer.request(WireMethod.transportWrite,
            payload: TransportBytes(channelID: channelID, bytes: bytes), context: context, response: Empty.self)
    }
    public func closeTransport(_ channel: TransportChannel) async throws {
        let _: Empty = try await peer.request(WireMethod.transportClose, payload: channel,
                                              context: context, response: Empty.self)
    }
    public func publishStatus(_ status: SessionStatus, revision: UInt64) async throws {
        try await peer.sendEvent(WireMethod.sessionStatus, payload: status, context: context, revision: revision)
    }
    public func publish(_ snapshot: DeviceSnapshot) async throws {
        try await peer.sendEvent(WireMethod.snapshot, payload: snapshot, context: context, revision: snapshot.revision)
    }
}

public actor ExtensionServer {
    private let manifest: ExtensionManifest
    private let provider: any ManufacturerProvider
    private let peer: PipePeer
    private var negotiated = false
    private var session: SessionContext?
    public init(manifest: ExtensionManifest, provider: any ManufacturerProvider, peer: PipePeer) {
        self.manifest = manifest; self.provider = provider; self.peer = peer
    }
    /// Pass the host's --extension-instance UUID argument. Returning on stdin EOF is mandatory.
    public static func run(manifest: ExtensionManifest, provider: any ManufacturerProvider) async throws {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--extension-instance"), arguments.indices.contains(index + 1),
              let instance = UUID(uuidString: arguments[index + 1]) else { throw IPCError.incompatible }
        let peer = PipePeer(input: .standardInput, output: .standardOutput, instanceID: instance, onClose: {
            // A trusted provider can still wedge during cleanup. Host pipe EOF must
            // bound the executable lifetime even if its cleanup never returns.
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { exit(0) }
        })
        let server = ExtensionServer(manifest: manifest, provider: provider, peer: peer)
        await server.run()
    }
    public func run() async {
        await peer.start { [weak self] message in
            guard let self else { throw IPCError.closed }
            return try await self.handle(message)
        }
        await peer.waitUntilClosed()
        if let session { await provider.close(session) }
    }
    private func handle(_ message: WireEnvelope) async throws -> Data {
        if message.method == WireMethod.handshake {
            guard !negotiated else { throw IPCError.incompatible }
            let hello = try message.decode(Handshake.self)
            guard hello.instanceID == message.instanceID, hello.extensionID == manifest.id,
                  hello.version == manifest.version,
                  Set(manifest.requiredServices).isSubset(of: Set(hello.services)),
                  let version = Set(hello.protocolVersions).intersection(manifest.protocolVersions).max(), version == 1
            else { throw IPCError.incompatible }
            negotiated = true
            return try JSONEncoder().encode(HandshakeReply(protocolVersion: version, extensionID: manifest.id, version: manifest.version))
        }
        guard negotiated else { throw IPCError.incompatible }
        switch message.method {
        case WireMethod.openSession:
            let request = try message.decode(OpenSession.self)
            guard request.context.instanceID == message.instanceID, request.context.deviceID == request.device.id,
                  manifest.models.contains(where: { $0.id == request.modelID }) else { throw IPCError.staleSession }
            if let session { await provider.close(session) }
            session = request.context
            await peer.setSession(request.context, preservingRequest: message.id)
            do {
                let snapshot = try await provider.open(request, client: ExtensionClient(peer: peer, context: request.context))
                guard session == request.context, snapshot.context == request.context else { throw IPCError.staleSession }
                return try JSONEncoder().encode(snapshot)
            } catch {
                await provider.close(request.context)
                if session == request.context { session = nil }
                throw error
            }
        case WireMethod.closeSession:
            guard let context = message.context, context == session else { throw IPCError.staleSession }
            await provider.close(context)
            session = nil
            // Keep the context through the close response; the next open replaces it.
            return try JSONEncoder().encode(Empty())
        case WireMethod.command, WireMethod.refresh:
            guard let context = message.context, context == session else { throw IPCError.staleSession }
            return try JSONEncoder().encode(await provider.command(try message.decode(DeviceOperation.self), context: context))
        default: throw IPCError.remote("Unknown method: \(message.method)")
        }
    }
}
