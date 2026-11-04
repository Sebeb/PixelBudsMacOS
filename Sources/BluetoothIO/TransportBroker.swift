import Foundation
import IOKit
import HeadphoneCore
import ExtensionProtocol
@preconcurrency import IOBluetooth

public struct BluetoothInventory {
    /// Reads cached paired-device metadata without establishing a Bluetooth link.
    public static func pairedDevices() -> [DeviceIdentity] {
        guard BluetoothAuthorization.current() == .allowed else { return [] }
        return ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []).compactMap { device in
            guard let id = device.addressString else { return nil }
            let record = device.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: 0x1200))
            let manufacturer = record?.getAttributeDataElement(0x0201)?.getNumberValue()?.intValue
            let product = record?.getAttributeDataElement(0x0202)?.getNumberValue()?.intValue
            return DeviceIdentity(id: id, name: device.name ?? id,
                manufacturerID: manufacturer.map { String(format: "%04x", $0) },
                productID: product.map { String(format: "%04x", $0) },
                serviceIDs: serviceIDs(in: device.services as? [IOBluetoothSDPServiceRecord] ?? []))
        }.sorted { $0.id < $1.id }
    }
    public static func isConnected(_ id: String) -> Bool {
        guard BluetoothAuthorization.current() == .allowed else { return false }
        return IOBluetoothDevice(addressString: id)?.isConnected() == true
    }

    static func serviceIDs(in records: [IOBluetoothSDPServiceRecord]) -> [String] {
        let values = records.flatMap { record in
            guard let classes = record.getAttributeDataElement(0x0001) else { return [String]() }
            // macOS flattens some cached one-element service-class sequences.
            let elements = classes.getUUIDValue() != nil ? [classes]
                : classes.getArrayValue() as? [IOBluetoothSDPDataElement] ?? []
            return elements.compactMap { element -> String? in
                guard let uuid = element.getUUIDValue()?.getWithLength(16), uuid.length == 16 else { return nil }
                let bytes = [UInt8](uuid as Data)
                return bytes.withUnsafeBufferPointer { NSUUID(uuidBytes: $0.baseAddress!).uuidString.lowercased() }
            }
        }
        return Array(Set(values)).sorted()
    }
}

/// A fake channel can exercise authorization and lifecycle without touching hardware.
public protocol BrokerChannel: Sendable {
    var inbound: AsyncStream<Data> { get }
    func write(_ data: Data) async throws
    func close() async
}
extension RFCOMMChannel: BrokerChannel {}

public actor BluetoothTransportBroker: HostTransportBroker {
    public typealias ChannelFactory = @Sendable (String, TransportOpen, Bool) async throws -> any BrokerChannel
    public typealias EventSink = @Sendable (String, Data, SessionContext) async throws -> Void
    private let factory: ChannelFactory
    private var context: SessionContext?
    private var services: Set<String> = []
    private var explicitConnectAvailable = false
    private var channels: [UUID: any BrokerChannel] = [:]
    private var readers: [UUID: Task<Void, Never>] = [:]
    private var sink: EventSink?

    public init(factory: @escaping ChannelFactory = { deviceID, request, proactive in
        try await BluetoothTransportBroker.openPlatformChannel(deviceID: deviceID, request: request, proactive: proactive)
    }) {
        self.factory = factory
    }
    public func authorize(_ context: SessionContext, services: [String], explicitlyConnect: Bool,
                          sink: @escaping EventSink) async {
        if let old = self.context { await closeSession(old) }
        self.context = context
        self.services = Set(services)
        self.explicitConnectAvailable = explicitlyConnect
        self.sink = sink
    }
    public func open(_ request: TransportOpen, context: SessionContext) async throws -> TransportChannel {
        guard self.context == context, services.contains(request.serviceID) else { throw IPCError.staleSession }
        // Only the host's explicit Connect grants a single proactive open.
        let proactive = explicitConnectAvailable
        explicitConnectAvailable = false
        let channel = try await factory(context.deviceID, request, proactive)
        guard self.context == context, !Task.isCancelled else {
            await channel.close()
            throw IPCError.staleSession
        }
        let id = UUID()
        channels[id] = channel
        readers[id] = Task { [weak self] in
            for await bytes in channel.inbound {
                guard !Task.isCancelled else { return }
                await self?.forward(bytes, channelID: id, context: context)
            }
            await self?.lost(id, context: context)
        }
        return TransportChannel(id: id)
    }
    public func write(_ request: TransportBytes, context: SessionContext) async throws {
        guard self.context == context, let channel = channels[request.channelID] else { throw IPCError.staleSession }
        do { try await channel.write(request.bytes) }
        catch {
            let platformError = error as NSError
            if platformError.domain == "RFCOMMTransport", platformError.code == Int(kIOReturnUnderrun) {
                throw IPCError.transportUnderrun
            }
            throw error
        }
        guard self.context == context else { throw IPCError.staleSession }
    }
    public func close(_ channel: TransportChannel, context: SessionContext) async {
        guard self.context == context else { return }
        readers.removeValue(forKey: channel.id)?.cancel()
        await channels.removeValue(forKey: channel.id)?.close()
    }
    public func closeSession(_ context: SessionContext) async {
        guard self.context == context else { return }
        self.context = nil
        let closing = channels.values
        channels.removeAll()
        readers.values.forEach { $0.cancel() }
        readers.removeAll()
        for channel in closing { await channel.close() }
        sink = nil
    }
    private func forward(_ bytes: Data, channelID: UUID, context: SessionContext) async {
        guard self.context == context, channels[channelID] != nil else { return }
        do { try await sink?(WireMethod.transportBytes, JSONEncoder().encode(TransportBytes(channelID: channelID, bytes: bytes)), context) }
        catch { await closeSession(context) }
    }
    private func lost(_ id: UUID, context: SessionContext) async {
        guard self.context == context, channels.removeValue(forKey: id) != nil else { return }
        readers.removeValue(forKey: id)
        try? await sink?(WireMethod.transportLost, JSONEncoder().encode(TransportChannel(id: id)), context)
    }
    public static func openPlatformChannel(deviceID: String, request: TransportOpen, proactive: Bool) async throws -> any BrokerChannel {
        try BluetoothAuthorization.requireAllowed()
        guard let device = IOBluetoothDevice(addressString: deviceID),
              let uuid = UUID(uuidString: request.serviceID) else { throw IPCError.remote("Invalid Bluetooth service") }
        var raw = uuid.uuid
        let bytes = withUnsafeBytes(of: &raw) { Array($0) }
        let channel = RFCOMMChannel()
        do {
            try await channel.open(on: device, timeout: request.optional ? 4 : 10, serviceUUID: bytes,
                                   refreshSDPIfMissing: !request.optional, requireConnected: !proactive)
            return channel
        } catch { await channel.close(); throw error }
    }
}
