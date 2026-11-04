import AppKit
import Combine
import XCTest
@testable import PixelBudsBar

@MainActor
final class MenuBarStatusTests: XCTestCase {
    func testSceneInsertionWritebackOnlyPublishesChanges() {
        _ = NSApplication.shared
        let delegate = AppDelegate()
        var insertions: [Bool] = []
        let observation = delegate.$statusIsInserted.dropFirst().sink { insertions.append($0) }
        defer { observation.cancel() }

        for _ in 0..<10 { delegate.setStatusInserted(true) }
        XCTAssertTrue(insertions.isEmpty)
        delegate.setStatusInserted(false)
        delegate.setStatusInserted(false)
        delegate.setStatusInserted(true)
        XCTAssertEqual(insertions, [false, true])
    }

    func testRecreatedLabelDoesNotRepublishTheSameAppearance() {
        _ = NSApplication.shared
        let delegate = AppDelegate()
        delegate.setStatusAppearance(.dark)
        var updates = 0
        let observation = delegate.$statusImage.dropFirst().sink { _ in updates += 1 }
        defer { observation.cancel() }

        for _ in 0..<10 { delegate.setStatusAppearance(.dark) }
        XCTAssertEqual(updates, 0)

        delegate.setStatusAppearance(.light)
        XCTAssertEqual(updates, 1)
        delegate.setStatusAppearance(.light)
        XCTAssertEqual(updates, 1)
    }
}
