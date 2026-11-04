import AppKit
import SwiftUI
import XCTest
@testable import PixelBudsBar

@MainActor
final class PassiveConnectionNativeTests: XCTestCase {
    func testNativeConnectionStates() throws {
        guard let directory = ProcessInfo.processInfo.environment["C1_NATIVE_EVIDENCE"] else {
            throw XCTSkip("Set C1_NATIVE_EVIDENCE to capture native popup states")
        }
        _ = NSApplication.shared
        let retained = BudsDisplayState(deviceID: "fixture", deviceName: "Pixel Buds Pro 2", model: .gen2)
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let states: [(String, BudsViewModel.ConnectionState, Bool)] = [
            ("disconnected", .idle, false), ("connecting", .connecting, false), ("error", .error("Fixture"), false),
            ("bluetooth-connected-idle", .idle, true), ("bluetooth-connected-error", .error("Fixture"), true)
        ]
        for (name, state, nativeConnected) in states {
            let content = PopupContentView(
                presentation: PopupPresentation(snapshot: nil, retained: retained, connection: state,
                                                nativeConnected: nativeConnected),
                selectedDeviceID: "fixture")
            let host = NSHostingView(rootView: content)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.bounds, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.title = "Passive connection QA: \(name)"
            window.contentView = host
            window.center()
            window.orderFrontRegardless()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            host.layoutSubtreeIfNeeded()
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(window.windowNumber),
                                 URL(fileURLWithPath: directory).appendingPathComponent("\(name).png").path]
            try capture.run()
            capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
            print("Native popup \(name): \(host.bounds.size)")
            window.close()
        }
    }
}
