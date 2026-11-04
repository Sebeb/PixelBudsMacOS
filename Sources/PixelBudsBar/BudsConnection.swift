import Foundation
import IOBluetooth
import MaestroIOBluetooth

/// Encapsulates one Maestro session: paired device → RFCOMM channel →
/// RpcConnection → MaestroService. Created on popover open, destroyed on close.
final class BudsConnection {
    enum ConnectError: Error, CustomStringConvertible {
        case noPairedBuds
        case rfcommOpen(Error)
        case channelResolution(Error)
        case timeout

        var description: String {
            switch self {
            case .noPairedBuds:
                return String(localized: "No paired Pixel Buds Pro found")
            case .rfcommOpen(let e):
                // A missing SDP record (even after a refresh) usually means the
                // buds aren't reachable for control right now — commonly because
                // multipoint focus is on another device (your phone). Don't
                // misattribute that to Chrome holding the channel.
                if let rf = e as? RFCOMMOpenError, case .noServiceRecord = rf {
                    return String(localized: "Couldn't reach the buds for control — they may be focused on another device (e.g. your phone). They should come back on their own; use Reconnect to retry now.")
                }
                return String(localized: "RFCOMM channel could not be opened — \(String(describing: e)). Another app (e.g. mypixelbuds.google.com in Chrome) may be holding the channel.")
            case .channelResolution(let e):
                return String(localized: "Maestro channel resolution failed: \(String(describing: e))")
            case .timeout:
                return String(localized: "Timed out connecting to the buds. Another app may be holding the channel — quit Chrome if mypixelbuds is open.")
            }
        }
    }

    enum Model: String, Codable {
        case gen1
        case gen2
        case unknown

        var supportsAdaptiveAnc: Bool {
            self == .gen2
        }

        var displayName: String {
            switch self {
            case .gen1: return "Pixel Buds Pro"
            case .gen2: return "Pixel Buds Pro 2"
            case .unknown: return "Pixel Buds (unknown model)"
            }
        }

        static func from(productID: Int?) -> Model {
            switch productID {
            case 0x3004: return .gen1
            case 0x3005: return .gen2
            default: return .unknown
            }
        }

        static func from(device: IOBluetoothDevice) -> Model {
            from(productID: MaestroChannelOpener.productID(for: device))
        }

    }

    let device: IOBluetoothDevice
    private(set) var service: MaestroService
    let model: Model
    /// Secondary RFCOMM channel that carries the GFPS Message Stream (used
    /// for ring-the-buds). Optional because not every firmware/CoD pair
    /// advertises the GFPS SDP record; the rest of the app works without it.
    let gfps: GFPSChannel?
    private let adapter: RFCOMMTransportAdapter
    let connection: RpcConnection

    func updateService(channel: UInt32) {
        self.service = MaestroService(connection: self.connection, channel: channel)
    }

    private init(
        device: IOBluetoothDevice,
        model: Model,
        adapter: RFCOMMTransportAdapter,
        connection: RpcConnection,
        service: MaestroService,
        gfps: GFPSChannel?
    ) {
        self.device = device
        self.model = model
        self.adapter = adapter
        self.connection = connection
        self.service = service
        self.gfps = gfps
    }

    static func open(device: IOBluetoothDevice, timeout seconds: TimeInterval = 15.0, explicitlyConnect: Bool = false) async throws -> BudsConnection {
        try await withThrowingTaskGroup(of: BudsConnection.self) { group in
            group.addTask { try await openImpl(device: device, explicitlyConnect: explicitlyConnect) }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw ConnectError.timeout
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else {
                throw ConnectError.timeout
            }
            return result
        }
    }

    private static func openImpl(device: IOBluetoothDevice, explicitlyConnect: Bool) async throws -> BudsConnection {
        let adapter = RFCOMMTransportAdapter()
        do {
            try await adapter.open(on: device, requireConnected: !explicitlyConnect)
        } catch {
            throw ConnectError.rfcommOpen(error)
        }
        let conn = RpcConnection(transport: adapter.transport)
        await conn.start()
        let channel: UInt32
        do {
            channel = try await ChannelResolver.resolve(on: conn)
        } catch {
            await conn.stop()
            await adapter.close()
            throw ConnectError.channelResolution(error)
        }
        let svc = MaestroService(connection: conn, channel: channel)
        let model = Model.from(device: device)
        // Best-effort GFPS opener — short timeout so a missing channel
        // doesn't block the rest of the connect path. Result is allowed to
        // be nil; UI hides the Ring button in that case.
        let gfps = await GFPSChannel.open(on: device, timeout: 4.0)
        let result = BudsConnection(
            device: device,
            model: model,
            adapter: adapter,
            connection: conn,
            service: svc,
            gfps: gfps
        )
        if Task.isCancelled {
            await result.close()
            throw CancellationError()
        }
        return result
    }

    func close() async {
        await connection.stop()
        await adapter.close()
        await gfps?.close()
    }
}
