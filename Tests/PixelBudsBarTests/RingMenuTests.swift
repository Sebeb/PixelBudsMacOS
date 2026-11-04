import AppKit
import XCTest
@testable import PixelBudsBar

@MainActor
final class RingMenuTests: XCTestCase {
    func testIdleMenuHasIndividualChoicesAndNoStopOrBoth() {
        let item = AppDelegate.makeRingMenuItem(canRing: true, components: 0, target: nil)
        XCTAssertEqual(item.title, "Ring")
        XCTAssertNotNil(item.submenu)
        XCTAssertTrue(item.isEnabled)
        XCTAssertEqual(item.submenu?.items.map(\.title), ["Ring both", "Ring left", "Ring right"])
        XCTAssertEqual(item.submenu?.items.map(\.tag), [3, 2, 1])
    }

    func testEveryActiveComponentReplacesTheWholeSubmenuWithStop() {
        for mask: UInt8 in [1, 2, 3] {
            let item = AppDelegate.makeRingMenuItem(canRing: true, components: mask, target: nil)
            XCTAssertEqual(item.title, "Stop ringing")
            XCTAssertNotNil(item.action)
            XCTAssertNil(item.submenu)
        }
    }

    func testUnknownStateDoesNotShowStopAndLostChannelDisablesChoices() {
        let unknown = AppDelegate.makeRingMenuItem(canRing: true, components: nil, target: nil)
        XCTAssertEqual(unknown.title, "Ring")
        let closed = AppDelegate.makeRingMenuItem(canRing: false, components: 2, target: nil)
        XCTAssertEqual(closed.title, "Ring")
        XCTAssertFalse(closed.isEnabled)
        XCTAssertTrue(closed.submenu!.items.allSatisfy { !$0.isEnabled })
    }
}
