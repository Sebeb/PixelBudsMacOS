import Foundation
import HeadphoneCore
import ExtensionProtocol
import ExtensionRuntime
import BluetoothIO

/// An installer-validated package. The installer owns trust and activation policy.
struct InstalledProvider: Sendable {
    var manifest: ExtensionManifest
    var executableURL: URL
    var resourcesURL: URL
}

final class BudsConnection: @unchecked Sendable {
    let process: ExtensionProcess
    let context: SessionContext
    let device: DeviceIdentity
    let broker: BluetoothTransportBroker
    let provider: InstalledProvider
    private init(process: ExtensionProcess, context: SessionContext, device: DeviceIdentity,
                 broker: BluetoothTransportBroker, provider: InstalledProvider) {
        self.process = process; self.context = context; self.device = device
        self.broker = broker; self.provider = provider
    }
    static func open(device: DeviceIdentity, provider: InstalledProvider, modelID: String,
                     explicitlyConnect: Bool) async throws -> (BudsConnection, DeviceSnapshot) {
        let broker = BluetoothTransportBroker()
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let compatibility = HostCompatibility(version: .init(1,0,0),
            osVersion: .init(os.majorVersion, os.minorVersion, os.patchVersion), architecture: architecture)
        let process = try await ExtensionProcess.launch(executable: provider.executableURL, manifest: provider.manifest,
                                                         compatibility: compatibility, broker: broker)
        let context = SessionContext(instanceID: process.instanceID, sessionID: UUID(), deviceID: device.id)
        await process.peer.setSession(context)
        let forwarder = BrokerEventForwarder(peer: process.peer)
        await broker.authorize(context, services: provider.manifest.transportServices, explicitlyConnect: explicitlyConnect) { method, data, context in
            try await forwarder.send(method, data: data, context: context)
        }
        let connection = BudsConnection(process: process, context: context, device: device, broker: broker, provider: provider)
        do {
            let snapshot = try await process.peer.request(WireMethod.openSession,
                payload: OpenSession(context: context, device: device, modelID: modelID), timeout: 20, response: DeviceSnapshot.self)
            return (connection, snapshot)
        } catch { await connection.close(); throw error }
    }
    func command(_ operation: DeviceOperation, deadline: Date = Date().addingTimeInterval(10)) async throws -> CommandResult {
        let result = try await process.peer.request(WireMethod.command, payload: operation, context: context,
            timeout: max(0.01, deadline.timeIntervalSinceNow), response: CommandResult.self)
        guard result.status == .confirmed || result.status == .accepted else {
            throw ProviderCommandError(description: result.message ?? result.status.rawValue,
                                       retryable: result.retryable)
        }
        return result
    }
    func close() async {
        await broker.closeSession(context)
        await process.stop()
    }
}

private actor BrokerEventForwarder {
    let peer: PipePeer
    var revision: UInt64 = 0
    init(peer: PipePeer) { self.peer = peer }
    func send(_ method: String, data: Data, context: SessionContext) async throws {
        revision += 1
        if method == WireMethod.transportBytes {
            try await peer.sendEvent(method, payload: JSONDecoder().decode(TransportBytes.self, from: data), context: context, revision: revision)
        } else {
            try await peer.sendEvent(method, payload: JSONDecoder().decode(TransportChannel.self, from: data), context: context, revision: revision)
        }
    }
}
