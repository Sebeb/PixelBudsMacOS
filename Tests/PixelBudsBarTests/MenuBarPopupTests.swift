import AppKit
import SwiftUI
import XCTest
@testable import PixelBudsBar

@MainActor
private final class PopupSizeFixture: ObservableObject {
    @Published var height: CGFloat = 80
}

private struct PopupLifetimeFixture: View {
    @ObservedObject var size: PopupSizeFixture
    var appear: () -> Void
    var disappear: () -> Void
    var body: some View {
        Text("Native popup fixture").frame(width: 360, height: size.height)
            .onAppear(perform: appear).onDisappear(perform: disappear)
    }
}

@MainActor
final class MenuBarPopupTests: XCTestCase {
    func testGlobalClickCoordinatesRemainIndependentOfCursorMovement() {
        let primary = CGRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertEqual(MenuBarPopupGeometry.screenPoint(quartz: CGPoint(x: 1100, y: 12), primaryScreen: primary),
                       NSPoint(x: 1100, y: 970))
        XCTAssertEqual(MenuBarPopupGeometry.screenPoint(quartz: CGPoint(x: -400, y: -100), primaryScreen: primary),
                       NSPoint(x: -400, y: 1082), "Displays above and left of the primary retain global coordinates")
        XCTAssertEqual(MenuBarPopupGeometry.screenPoint(quartz: CGPoint(x: 1700, y: 1100), primaryScreen: primary),
                       NSPoint(x: 1700, y: -118), "Displays below and right use the same primary-screen origin")
    }

    func testContentResizeKeepsTopAnchoredToCurrentButton() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = CGRect(x: 0, y: 38, width: 1512, height: 912)
        let button = CGRect(x: 1100, y: 950, width: 64, height: 32)
        let small = MenuBarPopupGeometry.frame(contentSize: CGSize(width: 360, height: 250),
                                               button: button, screen: screen, visible: visible)
        let tall = MenuBarPopupGeometry.frame(contentSize: CGSize(width: 360, height: 420),
                                              button: button, screen: screen, visible: visible)
        XCTAssertEqual(small.maxY, button.minY - MenuBarPopupGeometry.gap)
        XCTAssertEqual(tall.maxY, small.maxY)
        XCTAssertEqual(small.midX, button.midX)
        let moved = MenuBarPopupGeometry.frame(contentSize: tall.size,
                                               button: button.offsetBy(dx: -200, dy: 0), screen: screen, visible: visible)
        XCTAssertEqual(moved.midX, button.midX - 200)
    }

    func testSecondaryScreenEdgesAndRevealedMenuBar() {
        let screen = CGRect(x: -1920, y: -300, width: 1920, height: 1080)
        // Autohide makes visibleFrame reach the top; the live button still wins.
        let visible = screen.insetBy(dx: 0, dy: 20)
        for x in [-1920.0, -30.0] {
            let button = CGRect(x: x, y: 756, width: 30, height: 24)
            let frame = MenuBarPopupGeometry.frame(contentSize: CGSize(width: 360, height: 1500),
                                                   button: button, screen: screen, visible: visible)
            XCTAssertGreaterThanOrEqual(frame.minX, screen.minX)
            XCTAssertLessThanOrEqual(frame.maxX, screen.maxX)
            XCTAssertEqual(frame.maxY, 753)
            XCTAssertEqual(frame.minY, visible.minY)
        }
    }

    func testNativePopupLifetimeWithInertContent() throws {
        guard ProcessInfo.processInfo.environment["MENU_BAR_POPUP_NATIVE_EVIDENCE"] != nil else {
            throw XCTSkip("Set MENU_BAR_POPUP_NATIVE_EVIDENCE to exercise an inert native status popup")
        }
        _ = NSApplication.shared
        let delegate = AppDelegate()
        var appears = 0
        var disappears = 0
        let size = PopupSizeFixture()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let panel = MenuBarPopupPanel()
        let controller = NativeMenuBarController(delegate: delegate, statusItem: item, panel: panel) {
            AnyView(PopupLifetimeFixture(size: size, appear: { appears += 1 }, disappear: { disappears += 1 }))
        }
        defer { controller.invalidate() }
        func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.15)) }
        settle()
        XCTAssertEqual(appears, 0)
        for cycle in 1...3 {
            controller.togglePopup()
            settle()
            XCTAssertEqual(try XCTUnwrap(panel.popupContent.subviews.first).frame,
                           panel.popupContent.bounds, "Hosted content must match chrome on each presentation")
            XCTAssertEqual(appears, cycle)
            XCTAssertEqual(disappears, cycle - 1)
            if cycle == 1 {
                let top = panel.frame.maxY
                size.height = 260
                settle()
                XCTAssertEqual(panel.frame.height, 260)
                XCTAssertEqual(panel.frame.maxY, top)
                XCTAssertEqual(try XCTUnwrap(panel.popupContent.subviews.first).frame, panel.popupContent.bounds)
                XCTAssertEqual(appears, 1)
                XCTAssertEqual(disappears, 0)
            }
            if cycle == 2 { delegate.setStatusInserted(false) }
            else { controller.dismiss() }
            settle()
            XCTAssertEqual(disappears, cycle)
            controller.dismiss()
            settle()
            XCTAssertEqual(disappears, cycle)
            delegate.setStatusInserted(true)
            size.height = CGFloat(100 + cycle * 30)
        }
        controller.togglePopup()
        settle()
        let child = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        child.isReleasedWhenClosed = false
        panel.addChildWindow(child, ordered: .above)
        let inside = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: child.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
        controller.handleMouseDown(inside)
        XCTAssertTrue(panel.isVisible)
        panel.removeChildWindow(child)
        child.close()
        let outside = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
        controller.handleMouseDown(outside)
        settle()
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(disappears, 4)
        controller.togglePopup()
        settle()
        item.isVisible = false
        settle()
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(disappears, 5)
        delegate.setStatusInserted(true)
        settle()
        XCTAssertFalse(item.isVisible, "Model refresh must not undo an external menu bar removal")
    }

    func testStatusButtonActivationRetainsSelectionAndToggles() throws {
        guard let directory = ProcessInfo.processInfo.environment["MENU_BAR_POPUP_NATIVE_EVIDENCE"] else {
            throw XCTSkip("Set MENU_BAR_POPUP_NATIVE_EVIDENCE to exercise native status-button tracking")
        }
        _ = NSApplication.shared
        let delegate = AppDelegate()
        let positionKey = "NSStatusItem Preferred Position NoisePopupNativeFixture"
        UserDefaults.standard.set(0, forKey: positionKey)
        defer { UserDefaults.standard.removeObject(forKey: positionKey) }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "NoisePopupNativeFixture"
        let panel = MenuBarPopupPanel()
        let hud = MenuBarPopupPanel(material: .hudWindow)
        let controller = NativeMenuBarController(delegate: delegate, statusItem: item, panel: panel, noisePanel: hud) {
            AnyView(Text("Headphones").frame(width: 300, height: 200))
        }
        defer { controller.invalidate() }
        let button = controller.statusButton
        let image = try XCTUnwrap(NSImage(systemSymbolName: "headphones", accessibilityDescription: nil))
        image.isTemplate = true
        delegate.statusImage = image
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        func click() throws {
            button.performClick(nil)
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        try click()
        XCTAssertTrue(controller.isPopupVisible)
        XCTAssertEqual(button.state, .on, "Native mouse-up must retain selection while the popup is open")
        let selectedBitmap = try XCTUnwrap(button.bitmapImageRepForCachingDisplay(in: button.bounds))
        button.cacheDisplay(in: button.bounds, to: selectedBitmap)
        let sampleX = Int(3 * CGFloat(selectedBitmap.pixelsWide) / button.bounds.width)
        let selectedBackground = try XCTUnwrap(selectedBitmap.colorAt(x: sampleX, y: selectedBitmap.pixelsHigh / 2))
        XCTAssertGreaterThan(selectedBackground.alphaComponent, 0.1,
                             "Selection must paint a background, rather than only report AXSelected")
        try click()
        XCTAssertFalse(controller.isPopupVisible, "A second status click closes rather than reopens the popup")
        XCTAssertEqual(button.state, .off)
        controller.showNoiseHUD(.active, duration: .seconds(5))
        XCTAssertEqual(button.state, .on)
        // AppKit may clear the transient pressed highlight after mouse tracking.
        button.highlight(false)
        XCTAssertEqual(button.state, .on, "Notification selection must not depend on a pressed mouse")
        try click()
        XCTAssertFalse(controller.isNoiseHUDVisible)
        XCTAssertTrue(controller.isPopupVisible)
        XCTAssertEqual(button.state, .on)
        delegate.statusDescription = "Updated headphones"
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(button.state, .on)
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        let screen = try XCTUnwrap(panel.screen)
        capture.arguments = ["-x", "-R", "0,0,\(Int(screen.frame.width)),80", "\(directory)/status-selection.png"]
        print("Status selection: button \(button.window?.frame ?? .zero), selected=\(button.state.rawValue), pressed=\(button.isHighlighted)")
        try capture.run()
        capture.waitUntilExit()
        XCTAssertEqual(capture.terminationStatus, 0)
        controller.dismiss()
        XCTAssertEqual(button.state, .off)
    }

    func testGlobalDismissalUsesTheCapturedClickPosition() throws {
        guard ProcessInfo.processInfo.environment["MENU_BAR_POPUP_NATIVE_EVIDENCE"] != nil else {
            throw XCTSkip("Set MENU_BAR_POPUP_NATIVE_EVIDENCE for captured global-click verification")
        }
        _ = NSApplication.shared
        let delegate = AppDelegate()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let controller = NativeMenuBarController(delegate: delegate, statusItem: item) {
            AnyView(Text("Headphones").frame(width: 300, height: 200))
        }
        defer { controller.invalidate() }
        controller.togglePopup()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        let button = controller.statusButton
        let window = try XCTUnwrap(button.window)
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        let primary = try XCTUnwrap(NSScreen.screens.first)
        func click(x: CGFloat) throws -> NSEvent {
            let captured = CGPoint(x: x, y: primary.frame.maxY - rect.midY)
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                mouseCursorPosition: captured, mouseButton: .left))
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        controller.handleGlobalMouseEvent(try click(x: rect.midX))
        XCTAssertTrue(controller.isPopupVisible, "A status click must survive delayed global delivery")
        controller.handleGlobalMouseEvent(try click(x: rect.maxX + 100))
        XCTAssertFalse(controller.isPopupVisible, "Captured outside clicks still dismiss")
    }

    func testRemovalRecoveryRespectsAutohideAndPermissionTransitions() throws {
        guard ProcessInfo.processInfo.environment["MENU_BAR_POPUP_NATIVE_EVIDENCE"] != nil else {
            throw XCTSkip("Set MENU_BAR_POPUP_NATIVE_EVIDENCE to exercise an inert native status item")
        }
        _ = NSApplication.shared
        let delegate = AppDelegate()
        var allowed = true
        let access = BluetoothAccess(read: { allowed ? .allowed : .denied })
        access.refresh()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let controller = NativeMenuBarController(delegate: delegate, statusItem: item, bluetoothAccess: access) {
            AnyView(EmptyView())
        }
        defer { controller.invalidate() }
        XCTAssertTrue(item.isVisible)
        item.isVisible = false
        delegate.setStatusInserted(false)
        controller.restoreStatusItem()
        XCTAssertFalse(item.isVisible, "Explicit restore must retain requested autohide")
        delegate.setStatusInserted(true)
        XCTAssertTrue(item.isVisible)

        item.isVisible = false
        delegate.setStatusInserted(false)
        delegate.setStatusInserted(true)
        XCTAssertFalse(item.isVisible, "Ordinary status updates must retain intentional removal")
        access.refresh()
        XCTAssertFalse(item.isVisible, "Repeated authorization state must retain intentional removal")
        allowed = false
        access.refresh()
        XCTAssertTrue(item.isVisible, "Permission loss must clear the removal fence")
        item.isVisible = false
        access.refresh()
        XCTAssertFalse(item.isVisible, "Repeated missing permission must not continually reinsert the item")
        controller.restoreStatusItem()
        XCTAssertTrue(item.isVisible, "Explicit app reopen must clear the removal fence")
    }

    func testNativeStatusAccessibilityExportsTitleAndHelp() throws {
        guard ProcessInfo.processInfo.environment["MENU_BAR_POPUP_NATIVE_EVIDENCE"] != nil else {
            throw XCTSkip("Set MENU_BAR_POPUP_NATIVE_EVIDENCE to inspect an inert native status item")
        }
        _ = NSApplication.shared
        let delegate = AppDelegate()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let controller = NativeMenuBarController(delegate: delegate, statusItem: item) { AnyView(EmptyView()) }
        defer { controller.invalidate() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        for description in ["Fixture headphones, connected", "Fixture headphones, Bluetooth access required"] {
            delegate.statusDescription = description
            delegate.statusImage = NSImage(size: NSSize(width: 18, height: 22))
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let extras = try XCTUnwrap(NSApp.accessibilityExtrasMenuBar() as? NSAccessibilityProtocol)
            let children = (extras.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityProtocol }
            XCTAssertEqual(children.count, 1)
            let exportedItem = try XCTUnwrap(children.first)
            XCTAssertEqual(exportedItem.accessibilityRole(), .menuBarItem)
            XCTAssertEqual(exportedItem.accessibilityLabel(), description)
            XCTAssertEqual(exportedItem.accessibilityTitle(), description)
            XCTAssertEqual(exportedItem.accessibilityHelp(), description)
            print("Exported native status item: title=\(exportedItem.accessibilityTitle() ?? ""), help=\(exportedItem.accessibilityHelp() ?? "")")
        }
    }

    func testRenderIndependentNativeChromeFixtures() throws {
        guard let directory = ProcessInfo.processInfo.environment["MENU_BAR_POPUP_SCREENSHOT_EVIDENCE"] else {
            throw XCTSkip("Set MENU_BAR_POPUP_SCREENSHOT_EVIDENCE to capture native popup chrome through WindowServer")
        }
        _ = NSApplication.shared
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        for dark in [false, true] {
            let panel = MenuBarPopupPanel()
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: PopupContentView(
                presentation: PopupPresentation(snapshot: nil, retained: nil, connection: .idle))
                .environment(\.colorScheme, dark ? .dark : .light))
            let size = host.fittingSize
            let screen = try XCTUnwrap(NSScreen.main)
            let anchor = CGRect(x: screen.frame.midX, y: screen.visibleFrame.maxY, width: 30, height: 24)
            panel.setFrame(MenuBarPopupGeometry.frame(contentSize: size, button: anchor,
                                                      screen: screen.frame, visible: screen.visibleFrame), display: false)
            host.frame = CGRect(origin: .zero, size: size)
            panel.popupContent.addSubview(host)
            panel.orderFrontRegardless()
            defer { panel.close() }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            XCTAssertFalse(panel.isOpaque)
            if #available(macOS 26.0, *) {
                let glass = try XCTUnwrap(panel.contentView as? NSGlassEffectView)
                XCTAssertEqual(glass.cornerRadius, 26)
                XCTAssertTrue(glass.contentView === panel.popupContent)
            } else {
                XCTAssertEqual(panel.contentView?.layer?.cornerRadius, 16)
            }
            var escaped = 0
            panel.dismissPopup = { escaped += 1 }
            panel.cancelOperation(nil)
            XCTAssertEqual(escaped, 1)
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(panel.windowNumber),
                                 "\(directory)/popup-chrome-\(dark ? "dark" : "light").png"]
            try capture.run()
            capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
            print("Native fixture \(dark ? "dark" : "light"): \(panel.frame), button \(anchor), gap \(anchor.minY - panel.frame.maxY)")
        }
    }
}
