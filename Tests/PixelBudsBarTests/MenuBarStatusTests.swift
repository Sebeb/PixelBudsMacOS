import AppKit
import Combine
import XCTest
@testable import PixelBudsBar

@MainActor
final class MenuBarStatusTests: XCTestCase {
    func testEntryPointHasNoPlaceholderWindowScene() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let entry = try String(contentsOf: repository.appendingPathComponent("Sources/PixelBudsBar/PixelBudsBarApp.swift"))
        XCTAssertFalse(entry.contains("Settings {"), "A placeholder Settings scene opens a blank window at launch")
        XCTAssertFalse(entry.contains("WindowGroup {"), "The menu bar host must not create a startup window")
    }

    func testManualMenusRetainCommandsWithoutCreatingWindows() throws {
        _ = NSApplication.shared
        let delegate = AppDelegate()
        let windows = NSApp.windows.map(\.windowNumber)
        let menu = delegate.makeMainMenu()
        XCTAssertEqual(NSApp.windows.map(\.windowNumber), windows)
        let applicationMenu = try XCTUnwrap(menu.items.first?.submenu)
        let settings = try XCTUnwrap(applicationMenu.items.first { $0.keyEquivalent == "," })
        XCTAssertEqual(settings.title, "Settings…")
        XCTAssertEqual(settings.action, NSSelectorFromString("menuOpenSettings"))
        XCTAssertTrue(settings.target as? AppDelegate === delegate)
        let quit = try XCTUnwrap(applicationMenu.items.first { $0.keyEquivalent == "q" })
        XCTAssertEqual(quit.action, #selector(NSApplication.terminate(_:)))
        let file = try XCTUnwrap(menu.items.compactMap(\.submenu).first { $0.title == "File" })
        let close = try XCTUnwrap(file.items.first { $0.keyEquivalent == "w" })
        XCTAssertEqual(close.action, #selector(NSWindow.performClose(_:)))
        let edit = try XCTUnwrap(menu.items.compactMap(\.submenu).first { $0.title == "Edit" })
        let commands = [("Undo", "undo:", "z"), ("Redo", "redo:", "z"),
                        ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                        ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")]
        for (title, selector, key) in commands {
            let item = try XCTUnwrap(edit.items.first { $0.title == title })
            XCTAssertEqual(item.action, NSSelectorFromString(selector))
            XCTAssertEqual(item.keyEquivalent, key)
            XCTAssertNil(item.target, "Text commands must follow the first responder")
            XCTAssertEqual(item.keyEquivalentModifierMask, title == "Redo" ? [.command, .shift] : [.command])
        }
        let developers = menu.items.compactMap(\.submenu).filter { $0.title == "Developer" }
        XCTAssertEqual(developers.count, 1)
        let catalog = try XCTUnwrap(developers.first?.items.first)
        XCTAssertEqual(catalog.title, "Device Catalog…")
        XCTAssertEqual(catalog.action, NSSelectorFromString("menuOpenCatalog"))
        XCTAssertTrue(catalog.target as? AppDelegate === delegate)
    }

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
