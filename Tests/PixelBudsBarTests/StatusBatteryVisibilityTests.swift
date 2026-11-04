import XCTest
@testable import PixelBudsBar

final class StatusBatteryVisibilityTests: XCTestCase {
    func testRevealExpiresWithoutBeingExtendedByRedraws() {
        var visibility = StatusBatteryVisibility()
        visibility.update(connected: true, deviceID: "A", components: ["Left", "Right"], now: 100)
        XCTAssertEqual(visibility.revealUntil, 130)
        visibility.update(connected: true, deviceID: "A", components: ["Left", "Right"], now: 120)
        XCTAssertEqual(visibility.revealUntil, 130)
        for mode in [StatusBatteryMode.percentage, .verticalBar, .horizontalBar] {
            XCTAssertEqual(visibility.mode(preferred: mode, autohide: true, hasLowBattery: false, now: 129.99), mode)
            XCTAssertEqual(visibility.mode(preferred: mode, autohide: true, hasLowBattery: false, now: 130), .hidden)
            XCTAssertEqual(visibility.mode(preferred: mode, autohide: false, hasLowBattery: false, now: 200), mode)
            XCTAssertEqual(visibility.mode(preferred: mode, autohide: true, hasLowBattery: true, now: 200), mode)
        }
        XCTAssertEqual(visibility.mode(preferred: .hidden, autohide: true, hasLowBattery: true, now: 110), .hidden)
    }

    func testNewComponentsAndTargetsRevealAgainButRemovalDoesNot() {
        var visibility = StatusBatteryVisibility()
        visibility.update(connected: true, deviceID: "A", components: ["Left"], now: 100)
        visibility.update(connected: true, deviceID: "A", components: ["Left", "Case"], now: 120)
        XCTAssertEqual(visibility.revealUntil, 150)
        visibility.update(connected: true, deviceID: "A", components: ["Left"], now: 140)
        XCTAssertEqual(visibility.revealUntil, 150)
        visibility.update(connected: true, deviceID: "B", components: ["Left"], now: 160)
        XCTAssertEqual(visibility.revealUntil, 190)
        visibility.update(connected: false, deviceID: "B", components: [], now: 170)
        XCTAssertNil(visibility.revealUntil)
        visibility.update(connected: true, deviceID: "B", components: ["Left"], now: 180)
        XCTAssertEqual(visibility.revealUntil, 210)
    }

    func testOnlyAvailableLowBatteryOverridesAutohide() {
        var visibility = StatusBatteryVisibility()
        visibility.update(connected: true, deviceID: "A", components: ["Right"], now: 0)
        let staleLow = StatusDisplay.components(left: 0, leftKnown: true, right: 80, rightKnown: true,
                                               caseLevel: nil, caseKnown: false, leftAvailable: false)
        XCTAssertEqual(visibility.mode(preferred: .verticalBar, autohide: true,
                                       hasLowBattery: staleLow.contains { StatusDisplay.warns(level: $0.level) }, now: 31), .hidden)
        XCTAssertTrue(StatusDisplay.warns(level: 0))
        XCTAssertTrue(StatusDisplay.warns(level: 14))
        XCTAssertFalse(StatusDisplay.warns(level: 15))
        XCTAssertEqual(visibility.mode(preferred: .percentage, autohide: true, hasLowBattery: true, now: 31), .percentage)
        XCTAssertEqual(visibility.mode(preferred: .percentage, autohide: true, hasLowBattery: false, now: 32), .hidden)
    }
}
