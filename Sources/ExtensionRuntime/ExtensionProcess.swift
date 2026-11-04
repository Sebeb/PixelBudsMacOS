import Foundation
import Darwin
import HeadphoneCore
import ExtensionProtocol

/// Owns only its direct child. Trusted helpers must not daemonize or leak inherited pipes.
public final class ExtensionProcess: @unchecked Sendable {
    public let peer: PipePeer
    public let instanceID: UUID
    private let child: Process
    private let ownership: ChildOwnership
    private init(child: Process, peer: PipePeer, instanceID: UUID, ownership: ChildOwnership) {
        self.child = child; self.peer = peer; self.instanceID = instanceID; self.ownership = ownership
    }
    public static func launch(executable: URL, manifest: ExtensionManifest, compatibility: HostCompatibility,
                              broker: (any HostTransportBroker)? = nil) async throws -> ExtensionProcess {
        let version = try compatibility.negotiate(manifest)
        let instance = UUID()
        let child = Process()
        child.executableURL = executable
        child.arguments = ["--extension-instance", instance.uuidString]
        let input = Pipe(), output = Pipe()
        child.standardInput = input; child.standardOutput = output
        // Never leave an unread stderr pipe that can wedge the helper.
        child.standardError = FileHandle.nullDevice
        let ownership = ChildOwnership(child)
        let brokerLifetime = BrokerLifetime(broker: broker)
        let peer = PipePeer(input: output.fileHandleForReading, output: input.fileHandleForWriting,
                            instanceID: instance, onClose: {
                                ownership.stop()
                                Task { await brokerLifetime.close() }
                            })
        child.terminationHandler = { _ in Task { await peer.close() } }
        try child.run()
        try? input.fileHandleForReading.close(); try? output.fileHandleForWriting.close()
        let process = ExtensionProcess(child: child, peer: peer, instanceID: instance, ownership: ownership)
        await peer.start { request in
            guard let broker, let context = request.context else { throw IPCError.staleSession }
            try await brokerLifetime.observe(context)
            switch request.method {
            case WireMethod.transportOpen:
                let payload = try request.decode(TransportOpen.self)
                guard manifest.transportServices.contains(payload.serviceID) else { throw IPCError.remote("Undeclared service") }
                let channel = try await broker.open(payload, context: context)
                do { try await brokerLifetime.observe(context) }
                catch { await broker.close(channel, context: context); throw error }
                return try JSONEncoder().encode(channel)
            case WireMethod.transportWrite:
                try await broker.write(request.decode(TransportBytes.self), context: context)
            case WireMethod.transportClose:
                await broker.close(try request.decode(TransportChannel.self), context: context)
            default: throw IPCError.remote("Unknown host method")
            }
            return try JSONEncoder().encode(Empty())
        }
        do {
            let reply = try await peer.request(WireMethod.handshake,
                payload: Handshake(instanceID: instance, extensionID: manifest.id, version: manifest.version,
                                   protocolVersions: [version], services: Array(compatibility.services)),
                timeout: 5, response: HandshakeReply.self)
            guard reply.extensionID == manifest.id, reply.version == manifest.version, reply.protocolVersion == version else {
                throw IPCError.incompatible
            }
            return process
        } catch { await process.stop(); throw error }
    }
    public func stop() async { await peer.close(); ownership.stop() }
    public var isRunning: Bool { child.isRunning }
    deinit { ownership.stop(); let peer = peer; Task { await peer.close() } }
}

private final class ChildOwnership: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var stopped = false
    init(_ process: Process) { self.process = process }
    func stop() {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        stopped = true; lock.unlock()
        process.terminationHandler = nil
        guard process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [process] in
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }
}

private actor BrokerLifetime {
    private let broker: (any HostTransportBroker)?
    private var sessions: [UUID: SessionContext] = [:]
    private var closed = false
    init(broker: (any HostTransportBroker)?) { self.broker = broker }
    func observe(_ context: SessionContext) throws {
        guard !closed else { throw IPCError.closed }
        sessions[context.sessionID] = context
    }
    func close() async {
        guard !closed else { return }
        closed = true
        for context in sessions.values { await broker?.closeSession(context) }
        sessions.removeAll()
    }
}
