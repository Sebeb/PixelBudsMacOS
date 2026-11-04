import AppKit
import XCTest
@testable import PixelBudsBar

@MainActor
final class StatusPopupTests: XCTestCase {
    func testDropdownWindowsBelongToPopupForDismissal() {
        _ = NSApplication.shared
        let windows = (0..<4).map { _ in
            let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            return window
        }
        let (panel, dropdown, nested, unrelated) = (windows[0], windows[1], windows[2], windows[3])
        panel.addChildWindow(dropdown, ordered: .above)
        dropdown.addChildWindow(nested, ordered: .above)
        defer {
            dropdown.removeChildWindow(nested)
            panel.removeChildWindow(dropdown)
            windows.forEach { $0.close() }
        }
        XCTAssertTrue(StatusPopup.contains(panel, in: panel))
        XCTAssertTrue(StatusPopup.contains(dropdown, in: panel))
        XCTAssertTrue(StatusPopup.contains(nested, in: panel))
        XCTAssertFalse(StatusPopup.contains(unrelated, in: panel))
        XCTAssertFalse(StatusPopup.contains(nil, in: panel))
    }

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
