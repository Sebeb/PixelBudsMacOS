import AppKit
import XCTest
@testable import PixelBudsBar

@MainActor
final class StatusPopupTests: XCTestCase {
    func testPanelStartsBelowAnchorAndClampsAtScreenEdges() {
        let screen = NSRect(x: -800, y: 0, width: 1600, height: 900)
        let size = NSSize(width: 360, height: 300)
        for x in [-790.0, 0, 780] {
            let anchor = NSRect(x: x, y: 900, width: 24, height: 24)
            let frame = StatusPopup.frame(size: size, anchor: anchor, screen: screen)
            XCTAssertEqual(frame.maxY, anchor.minY - 4)
            XCTAssertGreaterThanOrEqual(frame.minX, screen.minX + 4)
            XCTAssertLessThanOrEqual(frame.maxX, screen.maxX - 4)
            XCTAssertEqual(frame.size, size)
        }
    }
}
