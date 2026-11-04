import XCTest
import IOBluetooth
@testable import BluetoothIO

final class InventoryTests: XCTestCase {
    func testCachedServiceClassesExposeNormalizedManufacturerUUIDs() throws {
        let sony = UUID(uuidString: "96CC203E-5068-46AD-B32D-E316F5E069BA")!
        var bytes = sony.uuid
        let custom = withUnsafeBytes(of: &bytes) { IOBluetoothSDPUUID(bytes: $0.baseAddress, length: 16) }
        let classes = try XCTUnwrap(IOBluetoothSDPDataElement(elementValue: [custom, IOBluetoothSDPUUID(uuid16: 0x1101)!] as NSArray))
        let record = try XCTUnwrap(IOBluetoothSDPServiceRecord(serviceDictionary: [NSNumber(value: 1): classes], device: nil))
        XCTAssertEqual(BluetoothInventory.serviceIDs(in: [record, record]), [
            "00001101-0000-1000-8000-00805f9b34fb", sony.uuidString.lowercased()
        ])
        XCTAssertEqual(BluetoothInventory.serviceIDs(in: []), [])
    }
    func testCachedSingletonServiceClassExposesSonyUUID() throws {
        let sony = UUID(uuidString: "96CC203E-5068-46AD-B32D-E316F5E069BA")!
        var bytes = sony.uuid
        let uuid = withUnsafeBytes(of: &bytes) { IOBluetoothSDPUUID(bytes: $0.baseAddress, length: 16) }
        let singleton = try XCTUnwrap(IOBluetoothSDPDataElement(elementValue: uuid))
        let record = try XCTUnwrap(IOBluetoothSDPServiceRecord(serviceDictionary: [NSNumber(value: 1): singleton], device: nil))
        XCTAssertEqual(BluetoothInventory.serviceIDs(in: [record]), [sony.uuidString.lowercased()])
    }

}
