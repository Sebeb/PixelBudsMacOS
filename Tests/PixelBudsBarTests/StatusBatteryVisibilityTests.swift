import XCTest
@testable import PixelBudsBar

final class StatusBatteryVisibilityTests: XCTestCase {
    func testIconsRevealEvenWithBatteryHidden() {
        var visibility = StatusBatteryVisibility()
        visibility.update(connected: true, deviceID: "A", components: ["Left"], now: 100)
        for mode in StatusAutohideMode.allCases {
            XCTAssertTrue(visibility.showsDeviceIcons(autohide: mode, hasLowBattery: false, now: 129.99))
            XCTAssertTrue(visibility.showsDeviceIcons(autohide: mode, hasLowBattery: true, now: 140))
            XCTAssertEqual(visibility.mode(preferred: .hidden, autohide: mode, hasLowBattery: true, now: 140), .hidden)
        }
        XCTAssertFalse(visibility.showsDeviceIcons(autohide: .batteryAndDeviceIcons, hasLowBattery: false, now: 130))
        XCTAssertTrue(visibility.showsDeviceIcons(autohide: .batteryIndicators, hasLowBattery: false, now: 130))
        XCTAssertTrue(visibility.showsDeviceIcons(autohide: .off, hasLowBattery: false, now: 130))
        XCTAssertEqual(visibility.mode(preferred: .percentage, autohide: .batteryAndDeviceIcons, hasLowBattery: false, now: 130), .hidden)
        XCTAssertEqual(visibility.mode(preferred: .percentage, autohide: .batteryAndDeviceIcons, hasLowBattery: true, now: 140), .percentage)
    }

    func testBooleanMigrationAndExistingPickerPreference() {
        let suite = "StatusAutohideTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for oldValue in [nil, false, true] as [Bool?] {
            defaults.removePersistentDomain(forName: suite)
            if let oldValue { defaults.set(oldValue, forKey: StatusDisplay.autohideBatteryKey) }
            StatusDisplay.migrateAutohide(in: defaults)
            XCTAssertEqual(defaults.string(forKey: StatusDisplay.autohideKey),
                           (oldValue == true ? StatusAutohideMode.batteryIndicators : .off).rawValue)
            defaults.set(StatusAutohideMode.batteryAndDeviceIcons.rawValue, forKey: StatusDisplay.autohideKey)
            StatusDisplay.migrateAutohide(in: defaults)
            XCTAssertEqual(defaults.string(forKey: StatusDisplay.autohideKey), StatusAutohideMode.batteryAndDeviceIcons.rawValue)
        }
    }

    func testRevealExpiresWithoutBeingExtendedByRedraws() {
        var visibility = StatusBatteryVisibility()
        visibility.update(connected: true, deviceID: "A", components: ["Left", "Right"], now: 100)
        XCTAssertEqual(visibility.revealUntil, 130)
        visibility.update(connected: true, deviceID: "A", components: ["Left", "Right"], now: 120)
        XCTAssertEqual(visibility.revealUntil, 130)
        for mode in [StatusBatteryMode.percentage, .verticalBar, .horizontalBar] {
            XCTAssertEqual(visibility.mode(preferred: mode, autohide: .batteryIndicators, hasLowBattery: false, now: 129.99), mode)
            XCTAssertEqual(visibility.mode(preferred: mode, autohide: .batteryIndicators, hasLowBattery: false, now: 130), .hidden)
            XCTAssertEqual(visibility.mode(preferred: mode, autohide: .off, hasLowBattery: false, now: 200), mode)
            XCTAssertEqual(visibility.mode(preferred: mode, autohide: .batteryIndicators, hasLowBattery: true, now: 200), mode)
        }
        XCTAssertEqual(visibility.mode(preferred: .hidden, autohide: .batteryIndicators, hasLowBattery: true, now: 110), .hidden)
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
        XCTAssertEqual(visibility.mode(preferred: .verticalBar, autohide: .batteryIndicators,
                                       hasLowBattery: staleLow.contains { StatusDisplay.warns(level: $0.level) }, now: 31), .hidden)
        XCTAssertTrue(StatusDisplay.warns(level: 0))
        XCTAssertTrue(StatusDisplay.warns(level: 14))
        XCTAssertFalse(StatusDisplay.warns(level: 15))
        XCTAssertEqual(visibility.mode(preferred: .percentage, autohide: .batteryIndicators, hasLowBattery: true, now: 31), .percentage)
        XCTAssertEqual(visibility.mode(preferred: .percentage, autohide: .batteryIndicators, hasLowBattery: false, now: 32), .hidden)
    }
}
