import AppKit
import SwiftUI
import XCTest
import HeadphoneCore
@testable import PixelBudsBar

@MainActor
final class NoiseControlNativeTests: XCTestCase {
    func testNativePopupQueuesSelectionWhileDocked() throws {
        guard let directory = ProcessInfo.processInfo.environment["NOISE_NATIVE_EVIDENCE"] else {
            throw XCTSkip("Set NOISE_NATIVE_EVIDENCE to verify native noise controls")
        }
        _ = NSApplication.shared
        final class Session {}
        let session = Session()
        var pending: NoiseMode?
        var writes: [NoiseMode] = []
        var ready = false
        var rejectedAttempts = 0
        let queue = NoiseControlQueue<Session>(retryDelay: .milliseconds(50), write: { _, state in
            guard ready else {
                rejectedAttempts += 1
                throw ProviderCommandError(description: "Not ready", retryable: true)
            }
            writes.append(state)
        },
            selectionChanged: { pending = $0 }, succeeded: { _ in }, failed: { _ in XCTFail("Unexpected failure") })
        queue.update(session: session, bothInCase: true)
        let snapshot = BudsViewModel.BudsSnapshot(model: .gen2, updatedAt: Date(),
            leftBattery: 90, leftCharging: true, rightBattery: 80, rightCharging: true,
            caseBattery: 70, caseChargingKnown: true, caseCharging: false,
            leftInCase: true, rightInCase: true, anc: .unknown,
            deviceName: "Pixel Buds Pro 2", supportsAdaptiveAnc: true)
        func content() -> PopupContentView {
            PopupContentView(presentation: PopupPresentation(snapshot: snapshot, retained: nil,
                connection: .connected, pendingAnc: pending), setAnc: queue.select)
        }
        let host = NSHostingView(rootView: content())
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Queued noise control QA"
        window.contentView = host
        window.center()
        window.orderFrontRegardless()
        defer { window.close() }
        func pump() { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        pump()
        let choices: [(CGFloat, NoiseMode)] = [(139, .active), (221, .aware), (303, .adaptive), (57, .off)]
        for (x, state) in choices {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type,
                    location: NSPoint(x: x, y: 77), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            pump()
            XCTAssertEqual(pending, state)
        }
        XCTAssertEqual(pending, .off)
        XCTAssertTrue(writes.isEmpty)
        host.rootView = content()
        pump()
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", String(window.windowNumber),
            URL(fileURLWithPath: directory).appendingPathComponent("docked-pending-off.png").path]
        try capture.run()
        capture.waitUntilExit()
        XCTAssertEqual(capture.terminationStatus, 0)
        queue.update(session: session, bothInCase: false)
        pump()
        XCTAssertGreaterThan(rejectedAttempts, 0)
        XCTAssertTrue(writes.isEmpty)
        XCTAssertEqual(pending, .off)
        ready = true
        pump()
        XCTAssertEqual(writes, [.off])
        XCTAssertNil(pending)
    }
}
