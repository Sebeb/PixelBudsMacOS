import AppKit
import SwiftUI
import XCTest
import ObjectiveC
@testable import PixelBudsBar

@MainActor
final class ConnectAnimationNativeTests: XCTestCase {
    func testReservedSpaceMotion() throws {
        guard let directory = ProcessInfo.processInfo.environment["CONNECT_NATIVE_EVIDENCE"] else {
            throw XCTSkip("Set CONNECT_NATIVE_EVIDENCE for native motion verification")
        }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let screen = NSScreen.main!
        let anchorWindow = FixtureAnchorPanel(contentRect: NSRect(x: screen.frame.midX, y: screen.frame.maxY - 24,
                                                       width: 28, height: 24),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        anchorWindow.isReleasedWhenClosed = false
        let anchor = NSView(frame: NSRect(x: 0, y: 0, width: 28, height: 24))
        anchorWindow.contentView = anchor
        anchorWindow.setFrame(NSRect(x: screen.frame.midX, y: screen.frame.maxY - 24, width: 28, height: 24), display: true)
        anchorWindow.orderFrontRegardless()
        defer { anchorWindow.close() }
        // SwiftUI exposes a read-only environment value. Override its native source
        // only inside this process, leaving the user's accessibility preferences alone.
        let original = class_getInstanceMethod(NSWorkspace.self, #selector(getter: NSWorkspace.accessibilityDisplayShouldReduceMotion))!
        let replacement = class_getInstanceMethod(NSWorkspace.self, #selector(NSWorkspace.fixtureReduceMotion))!
        for reduced in [false, true] {
            if reduced { method_exchangeImplementations(original, replacement) }
            defer { if reduced { method_exchangeImplementations(original, replacement) } }
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            let reference = NSHostingView(rootView: ConnectControl(action: {}).frame(width: 328))
            let naturalHeight = reference.fittingSize.height
            XCTAssertGreaterThan(naturalHeight, 16)
            let state = FixtureState()
            let host = NSHostingController(rootView: FixtureView(state: state))
            host.sizingOptions = [.preferredContentSize]
            let popup = StatusPopup()
            popup.contentViewController = host
            popup.show(relativeTo: anchor)
            defer { popup.performClose(nil) }
            pump(0.15)
            XCTAssertTrue(popup.isShown)
            let panel = host.view.window!
            var rows = ["direction,time,height,top,hostHeight"]
            for hidden in [true, false] {
                let initial = panel.frame.height
                state.hidden = hidden
                let start = Date()
                var heights: [CGFloat] = []
                var tops: [CGFloat] = []
                var capturedMiddle = false
                while Date().timeIntervalSince(start) < 0.45 {
                    pump(0.015)
                    if !capturedMiddle && Date().timeIntervalSince(start) > 0.11 {
                        let bitmap = panel.contentView!.bitmapImageRepForCachingDisplay(in: panel.contentView!.bounds)!
                        panel.contentView!.cacheDisplay(in: panel.contentView!.bounds, to: bitmap)
                        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(directory)/middle-\(reduced)-\(hidden).png"))
                        capturedMiddle = true
                    }
                    heights.append(panel.frame.height)
                    tops.append(panel.frame.maxY)
                    XCTAssertLessThanOrEqual(abs(host.view.frame.height - panel.frame.height), 1)
                    rows.append("\(hidden ? "remove" : "insert"),\(Date().timeIntervalSince(start)),\(panel.frame.height),\(panel.frame.maxY),\(host.view.frame.height)")
                }
                let final = panel.frame.height
                XCTAssertEqual(abs(final - initial), naturalHeight, accuracy: 1)
                XCTAssertLessThan((tops.max()! - tops.min()!), 1)
                if reduced {
                    XCTAssertLessThanOrEqual(Set(heights.map { Int($0 * 10) }).count, 2)
                } else {
                    XCTAssertGreaterThan(Set(heights.map { Int($0 * 10) }).count, 5)
                    XCTAssertTrue(heights.contains { $0 > min(initial, final) + 2 && $0 < max(initial, final) - 2 })
                }
                let capture = Process()
                capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-o", "-l", String(panel.windowNumber), "\(directory)/\(reduced)-\(hidden).png"]
                try capture.run()
                capture.waitUntilExit()
                XCTAssertEqual(capture.terminationStatus, 0)
            }
            state.hidden = true
            pump(0.35)
            for _ in 0..<8 {
                panel.selectNextKeyView(nil)
                let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: panel.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ",
                    isARepeat: false, keyCode: 49)!
                panel.sendEvent(key)
            }
            XCTAssertEqual(state.activations, 0)
            state.hidden = false
            pump(0.35)
            if !reduced {
                state.hidden = true
                pump(0.10)
                let turningHeight = panel.frame.height
                state.hidden = false
                var previous = turningHeight
                let start = Date()
                while Date().timeIntervalSince(start) < 0.4 {
                    pump(0.015)
                    let current = panel.frame.height
                    XCTAssertLessThan(abs(current - previous), 12)
                    rows.append("reverse,\(Date().timeIntervalSince(start)),\(current),\(panel.frame.maxY),\(host.view.frame.height)")
                    previous = current
                }
                XCTAssertGreaterThan(panel.frame.height, turningHeight + 5)
            }
            try rows.joined(separator: "\n").write(toFile: "\(directory)/motion-\(reduced).csv", atomically: true, encoding: .utf8)
        }
    }

    private func pump(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}

@MainActor
private final class FixtureState: ObservableObject {
    @Published var hidden = false
    var activations = 0
}

private struct FixtureView: View {
    @ObservedObject var state: FixtureState
    var body: some View {
        PopupContentView(presentation: PopupPresentation(snapshot: nil,
            retained: BudsDisplayState(deviceID: "fixture", deviceName: "Pixel Buds Pro 2", model: .gen2),
            connection: state.hidden ? .connecting : .idle), selectedDeviceID: "fixture",
            connect: { state.activations += 1 })
    }
}

private final class FixtureAnchorPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

extension NSWorkspace {
    @objc fileprivate func fixtureReduceMotion() -> Bool { true }
}
