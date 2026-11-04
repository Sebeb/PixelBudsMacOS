import XCTest
@testable import BluetoothIO

final class BluetoothAuthorizationTests: XCTestCase {
    func testNativeGuardRejectsEveryUnapprovedState() throws {
        for state in [BluetoothAuthorization.notDetermined, .denied, .restricted] {
            XCTAssertThrowsError(try BluetoothAuthorization.requireAllowed(read: { state })) {
                XCTAssertTrue($0 is BluetoothAccessRequired)
            }
        }
        XCTAssertNoThrow(try BluetoothAuthorization.requireAllowed(read: { .allowed }))
    }
}
