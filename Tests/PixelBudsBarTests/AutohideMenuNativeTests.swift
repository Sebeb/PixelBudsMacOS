import AppKit
import SwiftUI
import XCTest
import Vision
@testable import PixelBudsBar

@MainActor
final class AutohideMenuNativeTests: XCTestCase {
    func testBatteryHiddenDisablesOnlyIndicatorsAndRejectsSelection() throws {
        guard let directory = ProcessInfo.processInfo.environment["AUTOHIDE_NATIVE_EVIDENCE"] else {
            throw XCTSkip("Set AUTOHIDE_NATIVE_EVIDENCE to verify the native autohide menu")
        }
        _ = NSApplication.shared
        let suite = "AutohideMenuNativeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(StatusBatteryMode.hidden.rawValue, forKey: StatusDisplay.batteryKey)
        defaults.set(StatusAutohideMode.off.rawValue, forKey: StatusDisplay.autohideKey)
        let model = BudsViewModel(defaults: defaults, discoverDevices: { [] })
        let host = NSHostingView(rootView: SettingsView(model: model, loginItem: LoginItemManager(), tab: .general)
            .defaultAppStorage(defaults))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 520),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        func popups(in view: NSView) -> [NSPopUpButton] {
            (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap { popups(in: $0) }
        }
        let button = try XCTUnwrap(popups(in: host).first { $0.itemTitles.contains("Battery indicators") })
        XCTAssertEqual(button.accessibilityLabel(), "Autohide")
        let item = try XCTUnwrap(button.item(withTitle: "Battery indicators"))
        print("Battery Hidden: indicators menu item enabled=\(item.isEnabled)")
        XCTAssertFalse(item.isEnabled)
        XCTAssertTrue(try XCTUnwrap(button.item(withTitle: "Battery + device icons")).isEnabled)
        XCTAssertTrue(try XCTUnwrap(button.item(withTitle: "Off")).isEnabled)
        button.select(item)
        button.sendAction(button.action, to: button.target)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        print("Selection after disabled item action: \(defaults.string(forKey: StatusDisplay.autohideKey) ?? "nil")")
        XCTAssertEqual(defaults.string(forKey: StatusDisplay.autohideKey), StatusAutohideMode.off.rawValue)
        button.selectItem(withTitle: "Battery + device icons")
        button.sendAction(button.action, to: button.target)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(defaults.string(forKey: StatusDisplay.autohideKey), StatusAutohideMode.batteryAndDeviceIcons.rawValue)

        let cases: [(String, Bool, StatusAutohideMode, Bool, Bool)] = [
            ("disconnected-callout", true, .off, true, true),
            ("icons-callout", false, .batteryAndDeviceIcons, false, true),
            ("icons-noise-no-callout", false, .batteryAndDeviceIcons, true, false),
            ("off-no-callout", false, .off, false, false)
        ]
        for (name, hideDisconnected, autohide, noise, expected) in cases {
            defaults.set(hideDisconnected, forKey: StatusDisplay.hideDisconnectedKey)
            defaults.set(autohide.rawValue, forKey: StatusDisplay.autohideKey)
            defaults.set(noise, forKey: StatusDisplay.noiseKey)
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            host.layoutSubtreeIfNeeded()
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            let screenshot = URL(fileURLWithPath: directory).appendingPathComponent("autohide-\(name).png")
            capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), screenshot.path]
            try capture.run()
            capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            // Test executables cannot initialize the neural-engine OCR model reliably.
            for (stage, devices) in try request.supportedComputeStageDevices {
                request.setComputeDevice(devices.first { if case .cpu = $0 { return true }; return false }, for: stage)
            }
            try VNImageRequestHandler(url: screenshot).perform([request])
            let hasCallout = (request.results ?? []).contains {
                $0.topCandidates(1).first?.string.contains("Open Pixel Buds Bar") == true
            }
            XCTAssertEqual(hasCallout, expected, name)
            print("\(name): rendered callout present=\(hasCallout)")
        }
        defaults.set(StatusBatteryMode.verticalBar.rawValue, forKey: StatusDisplay.batteryKey)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(try XCTUnwrap(button.item(withTitle: "Battery indicators")).isEnabled)
    }
}
