import Foundation
import IOBluetooth
@_exported import Maestro
@_exported import BluetoothIO

public let maestroUUIDBytes: [UInt8] = [
    0x25, 0xe9, 0x7f, 0xf7,
    0x24, 0xce,
    0x4c, 0x4c,
    0x89, 0x51,
    0xf7, 0x64, 0xa7, 0x08, 0xf7, 0xb5,
]

/// Compatibility adapter for the standalone protocol diagnostics.
public final class RFCOMMTransportAdapter: @unchecked Sendable {
    private let channel = RFCOMMChannel()
    public init() {}
    public func open(on device: IOBluetoothDevice, timeout: TimeInterval = 10,
                     serviceUUID: [UInt8] = maestroUUIDBytes, refreshSDPIfMissing: Bool = true,
                     requireConnected: Bool = false) async throws {
        try await channel.open(on: device, timeout: timeout, serviceUUID: serviceUUID,
                               refreshSDPIfMissing: refreshSDPIfMissing, requireConnected: requireConnected)
    }
    public func close() async { await channel.close() }
    public var transport: MaestroTransport {
        MaestroTransport(send: { [channel] in try await channel.write($0) }, inbound: channel.inbound)
    }
}
