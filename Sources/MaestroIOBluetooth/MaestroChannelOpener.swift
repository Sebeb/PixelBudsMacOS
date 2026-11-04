import Foundation
import IOBluetooth

public enum MaestroChannelOpener {
    /// Cached SDP Device ID attributes remain available while disconnected.
    public static func productID(for device: IOBluetoothDevice) -> Int? {
        guard let record = device.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: 0x1200)),
              record.getAttributeDataElement(0x0201)?.getNumberValue()?.intValue == 0x00e0 else { return nil }
        return record.getAttributeDataElement(0x0202)?.getNumberValue()?.intValue
    }

    public static func pairedBuds() -> [IOBluetoothDevice] {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        return paired.filter { d in
            if let product = productID(for: d), [0x3004, 0x3005].contains(product) { return true }
            let cod = UInt32(d.classOfDevice)
            return (cod == 0x240404 || cod == 0x244404)
                && (d.name ?? "").lowercased().contains("pixel buds")
        }.sorted { ($0.addressString ?? "") < ($1.addressString ?? "") }
    }

    public static func findFirstPairedBuds() -> IOBluetoothDevice? {
        let paired = pairedBuds()
        return paired.first { $0.isConnected() } ?? paired.first
    }
}
