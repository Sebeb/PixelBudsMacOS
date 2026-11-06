import AppKit
import SwiftUI
import XCTest
import HeadphoneCore
import ExtensionProtocol
@testable import PixelBudsBar

@MainActor
final class NoiseShortcutTests: XCTestCase {
    private func fixture() -> DeviceSnapshot {
        let modes: [NoiseModeDescriptor] = [
            .init(id: "nc-20", name: "Noise cancelling", category: "cancellation"),
            .init(id: "wind-30", name: "Wind reduction", category: "cancellation"),
            .init(id: "ambient-10", name: "Ambient sound", category: "transparency")]
        let profile = ModelProfile(id: "fixture", manufacturer: "Fixture", name: "Headset", verification: .untested,
            components: [], features: [.init(id: CommonFeature.noiseControl, name: "Noise control", verification: .untested,
                access: .readWrite, editor: .choice, choices: modes.map { .init(id: $0.id, name: $0.name) }, noiseModes: modes)])
        return DeviceSnapshot(context: .init(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture"), profile: profile,
            revision: 1, features: [.init(id: CommonFeature.noiseControl, value: .choice("nc-20"), availability: .ready)])
    }

    func testCycleUsesAdvertisedOrderAndLatestPendingIdentity() throws {
        let state = fixture()
        let second = try XCTUnwrap(NoiseShortcut.next(in: state, pending: nil))
        XCTAssertEqual(second.id, "wind-30")
        let third = try XCTUnwrap(NoiseShortcut.next(in: state, pending: second))
        XCTAssertEqual(third.id, "ambient-10")
        XCTAssertEqual(NoiseShortcut.next(in: state, pending: third)?.id, "nc-20")
    }

    func testUnavailableUnreadReadOnlyAndSingleModeDoNotCycle() {
        var state = fixture()
        state.features[0].value = nil
        XCTAssertNil(NoiseShortcut.next(in: state, pending: nil))
        state = fixture()
        state.features[0].availability = .loading
        XCTAssertNil(NoiseShortcut.next(in: state, pending: nil))
        state = fixture()
        state.profile.features[0].access = .readOnly
        XCTAssertNil(NoiseShortcut.next(in: state, pending: nil))
        state = fixture()
        state.profile.features[0].choices.removeLast(2)
        XCTAssertNil(NoiseShortcut.next(in: state, pending: nil))
    }

    func testAcceptedNeedsFreshMatchingTelemetry() async throws {
        var state = fixture()
        let mode = try XCTUnwrap(NoiseShortcut.next(in: state, pending: nil))
        state.features[0].value = .choice(mode.id)
        do {
            try await NoiseShortcut.confirm(.init(status: .accepted), mode: mode, after: 1, timeout: .milliseconds(60)) { state }
            XCTFail("A retained value must not confirm a write")
        } catch {}
        state.revision = 2
        try await NoiseShortcut.confirm(.init(status: .accepted), mode: mode, after: 1) { state }
        try await NoiseShortcut.confirm(.init(status: .confirmed), mode: mode, after: 2) { nil }
        do {
            try await NoiseShortcut.confirm(.init(status: .rejected), mode: mode, after: 1) { state }
            XCTFail("A rejection must not become success")
        } catch {}
        do {
            try await NoiseShortcut.confirm(.init(status: .accepted), mode: mode, after: 1) { throw CancellationError() }
            XCTFail("A replaced session must not confirm")
        } catch {}
    }

    func testNativeHUDLifetimeAndMainPopupExclusion() throws {
        guard let directory = ProcessInfo.processInfo.environment["NOISE_SHORTCUT_NATIVE_EVIDENCE"] else {
            throw XCTSkip("Set NOISE_SHORTCUT_NATIVE_EVIDENCE for isolated native HUD verification")
        }
        _ = NSApplication.shared
        let delegate = AppDelegate()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let hud = MenuBarPopupPanel()
        let panel = MenuBarPopupPanel()
        let controller = NativeMenuBarController(delegate: delegate, statusItem: item, panel: panel, noisePanel: hud) {
            AnyView(Text("Headphones").frame(width: 300, height: 200))
        }
        defer { controller.invalidate() }
        func settle(_ seconds: Double = 0.15) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        settle()
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            hud.appearance = NSAppearance(named: appearance)
            controller.showNoiseHUD(.active)
            settle()
            XCTAssertTrue(controller.isNoiseHUDVisible)
            XCTAssertFalse(controller.isPopupVisible)
            XCTAssertTrue(item.button?.isHighlighted == true)
            XCTAssertGreaterThan(hud.frame.width, 230)
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(hud.windowNumber), "\(directory)/noise-hud-\(appearance.rawValue).png"]
            try capture.run()
            capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
        }
        controller.showNoiseHUD(.aware, duration: .milliseconds(100))
        settle(0.04)
        controller.showNoiseHUD(.adaptive, duration: .milliseconds(300))
        settle(0.15)
        XCTAssertTrue(controller.isNoiseHUDVisible, "The old timer must not close a newer HUD")
        settle(0.25)
        XCTAssertFalse(controller.isNoiseHUDVisible)
        XCTAssertFalse(item.button?.isHighlighted == true)
        controller.showNoiseHUD(.aware)
        settle(1.7)
        XCTAssertTrue(controller.isNoiseHUDVisible, "Default feedback should remain visible for about two seconds")
        settle(0.45)
        XCTAssertFalse(controller.isNoiseHUDVisible)
        XCTAssertFalse(item.button?.isHighlighted == true)
        controller.showNoiseHUD(.aware)
        settle()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type,
                location: NSPoint(x: hud.frame.width / 2, y: hud.frame.height / 2), modifierFlags: [],
                timestamp: 0, windowNumber: hud.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))
            hud.sendEvent(event)
        }
        settle()
        XCTAssertTrue(controller.isPopupVisible)
        XCTAssertFalse(controller.isNoiseHUDVisible)
        XCTAssertTrue(item.button?.isHighlighted == true)
        controller.showNoiseHUD(.active)
        XCTAssertFalse(controller.isNoiseHUDVisible)
        XCTAssertTrue(controller.isPopupVisible)
        controller.dismiss()
        XCTAssertFalse(item.button?.isHighlighted == true)
    }
}
