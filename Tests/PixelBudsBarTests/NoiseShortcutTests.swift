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

    func testDirectShortcutsUseCategoriesAndAdvertisedSelectableIDs() {
        var state = fixture()
        XCTAssertEqual(NoiseShortcut.mode(for: .ambient, in: state, bothInCase: false)?.id, "ambient-10")
        XCTAssertEqual(NoiseShortcut.mode(for: .noiseCancellation, in: state, bothInCase: false)?.id, "nc-20")
        XCTAssertNil(NoiseShortcut.mode(for: .off, in: state, bothInCase: false))
        let off = NoiseModeDescriptor(id: "vendor-bypass", name: "Normal", category: "off")
        state.profile.features[0].noiseModes.append(off)
        state.profile.features[0].choices.append(.init(id: off.id, name: off.name))
        XCTAssertEqual(NoiseShortcut.mode(for: .off, in: state, bothInCase: false)?.id, off.id)
        state.profile.features[0].choices.removeAll { $0.id == "nc-20" }
        XCTAssertEqual(NoiseShortcut.mode(for: .noiseCancellation, in: state, bothInCase: false)?.id, "wind-30",
                       "The target must be a selectable provider mode, even when multiple modes share a category")
    }

    func testDirectShortcutsDoNotRequireCurrentValueOrMultipleModes() {
        var state = fixture()
        state.features[0].value = nil
        state.profile.features[0].choices = [.init(id: "ambient-10", name: "Ambient sound")]
        XCTAssertEqual(NoiseShortcut.mode(for: .ambient, in: state, bothInCase: false)?.id, "ambient-10")
        XCTAssertNil(NoiseShortcut.next(in: state, pending: nil))
    }

    func testDirectShortcutsRejectUnavailableReadOnlyUnsupportedAndDockedState() {
        var state = fixture()
        XCTAssertNil(NoiseShortcut.mode(for: .ambient, in: state, bothInCase: true))
        state.features[0].availability = .loading
        XCTAssertNil(NoiseShortcut.mode(for: .ambient, in: state, bothInCase: false))
        state = fixture()
        state.profile.features[0].access = .readOnly
        XCTAssertNil(NoiseShortcut.mode(for: .ambient, in: state, bothInCase: false))
        state = fixture()
        state.profile.features[0].verification = .unsupported
        XCTAssertNil(NoiseShortcut.mode(for: .ambient, in: state, bothInCase: false))
        state = fixture()
        state.profile.features.removeAll()
        XCTAssertNil(NoiseShortcut.mode(for: .ambient, in: state, bothInCase: false))
    }

    func testFeedbackRequiresFreshTelemetryAndRejectsSupersededCompletions() throws {
        var state = fixture()
        let first = try XCTUnwrap(NoiseShortcut.next(in: state, pending: nil))
        let second = try XCTUnwrap(NoiseShortcut.next(in: state, pending: first))
        var shown: [NoiseMode] = []
        let feedback = NoiseShortcutFeedback { shown.append($0) }
        feedback.begin(first)
        let oldToken = try XCTUnwrap(feedback.token)
        feedback.completed(.init(status: .accepted), token: oldToken, context: state.context, revision: 1, snapshot: state)
        XCTAssertTrue(shown.isEmpty)
        feedback.begin(second)
        let token = try XCTUnwrap(feedback.token)
        feedback.completed(.init(status: .confirmed), token: oldToken, context: state.context, revision: 1, snapshot: state)
        XCTAssertTrue(shown.isEmpty, "Superseded writes must not display feedback")
        state.features[0].value = .choice(second.id)
        feedback.completed(.init(status: .accepted), token: token, context: state.context, revision: 1, snapshot: state)
        XCTAssertTrue(shown.isEmpty, "A retained matching value cannot confirm")
        state.revision = 2
        feedback.update(state)
        XCTAssertEqual(shown, [second])
        feedback.update(state)
        XCTAssertEqual(shown, [second], "Each shortcut emits at most once")
        feedback.begin(first)
        feedback.completed(.init(status: .confirmed), token: try XCTUnwrap(feedback.token), context: state.context, revision: 2, snapshot: state)
        XCTAssertEqual(shown, [second, first])
    }

    func testFeedbackCancellationSessionReplacementRejectionAndExpiry() async throws {
        var state = fixture()
        let mode = try XCTUnwrap(NoiseShortcut.next(in: state, pending: nil))
        var shown: [NoiseMode] = []
        let feedback = NoiseShortcutFeedback { shown.append($0) }
        for replacement in [false, true] {
            feedback.begin(mode)
            feedback.completed(.init(status: .accepted), token: try XCTUnwrap(feedback.token),
                context: state.context, revision: 1, snapshot: state)
            if replacement {
                state.context = .init(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture")
                feedback.update(state)
            } else { feedback.cancel() }
            state.revision = 2
            state.features[0].value = .choice(mode.id)
            feedback.update(state)
            XCTAssertTrue(shown.isEmpty)
            state = fixture()
        }
        feedback.begin(mode)
        feedback.completed(.init(status: .rejected), token: try XCTUnwrap(feedback.token), context: state.context, revision: 1, snapshot: state)
        XCTAssertNil(feedback.token)
        feedback.begin(mode)
        feedback.completed(.init(status: .accepted), token: try XCTUnwrap(feedback.token), context: state.context,
            revision: 1, snapshot: state, timeout: .milliseconds(20))
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertNil(feedback.token)
        XCTAssertTrue(shown.isEmpty)
    }

    func testAcceptedFeedbackDoesNotBlockSharedQueueOrFailWrites() async throws {
        final class Session {}
        let state = fixture()
        let first = try XCTUnwrap(NoiseShortcut.next(in: state, pending: nil))
        let second = try XCTUnwrap(NoiseShortcut.next(in: state, pending: first))
        var shown: [NoiseMode] = []
        var writes: [NoiseMode] = []
        let feedback = NoiseShortcutFeedback { shown.append($0) }
        let queue = NoiseControlQueue<Session>(write: { _, mode in
            writes.append(mode)
            if let token = feedback.token, feedback.target == mode {
                feedback.completed(.init(status: .accepted), token: token, context: state.context, revision: 1, snapshot: state)
            }
        }, selectionChanged: { _ in }, succeeded: { _ in }, failed: { _ in XCTFail("Feedback cannot fail a write") })
        queue.update(session: Session(), bothInCase: false)
        feedback.begin(first)
        try await queue.selectAndWait(first, deadline: Date().addingTimeInterval(1))
        XCTAssertNotNil(feedback.token, "Confirmation remains pending after queue completion")
        feedback.cancel()
        try await queue.selectAndWait(second, deadline: Date().addingTimeInterval(1))
        XCTAssertEqual(writes, [first, second], "A subsequent choice must not wait for HUD confirmation")
        XCTAssertTrue(shown.isEmpty)
    }

    func testDockedShortcutDoesNotChooseAQueuedMode() {
        let state = fixture()
        XCTAssertNil(NoiseShortcut.next(in: state, pending: nil, bothInCase: true))
        XCTAssertNotNil(NoiseShortcut.next(in: state, pending: nil, bothInCase: false))
    }

    func testNativeHUDLifetimeAndMainPopupExclusion() throws {
        guard let directory = ProcessInfo.processInfo.environment["NOISE_SHORTCUT_NATIVE_EVIDENCE"] else {
            throw XCTSkip("Set NOISE_SHORTCUT_NATIVE_EVIDENCE for isolated native HUD verification")
        }
        _ = NSApplication.shared
        let delegate = AppDelegate()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let hud = MenuBarPopupPanel(material: .hudWindow)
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
            XCTAssertTrue(controller.statusButton.state == .on)
            XCTAssertGreaterThanOrEqual(hud.frame.width, 292)
            XCTAssertEqual(hud.frame.height, 64)
            if #available(macOS 26.0, *) {
                let glass = try XCTUnwrap(hud.contentView as? NSGlassEffectView)
                XCTAssertEqual(glass.style, .clear)
                XCTAssertEqual(glass.cornerRadius, 32)
                XCTAssertTrue(glass.contentView === hud.popupContent)
                XCTAssertFalse(hud.hasShadow)
            }
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(hud.windowNumber), "\(directory)/noise-hud-\(appearance.rawValue).png"]
            try capture.run()
            capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
            let screen = try XCTUnwrap(hud.screen)
            let region = "\(Int(hud.frame.minX)),\(Int(screen.frame.maxY - hud.frame.maxY)),\(Int(hud.frame.width)),\(Int(hud.frame.height))"
            let composite = Process()
            composite.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            composite.arguments = ["-x", "-R", region, "\(directory)/noise-hud-composited-\(appearance.rawValue).png"]
            try composite.run()
            composite.waitUntilExit()
            XCTAssertEqual(composite.terminationStatus, 0)
        }
        controller.showNoiseHUD(.aware, duration: .milliseconds(100))
        settle(0.04)
        controller.showNoiseHUD(.adaptive, duration: .milliseconds(300))
        settle(0.15)
        XCTAssertTrue(controller.isNoiseHUDVisible, "The old timer must not close a newer HUD")
        settle(0.25)
        XCTAssertFalse(controller.isNoiseHUDVisible)
        XCTAssertFalse(controller.statusButton.state == .on)
        controller.showNoiseHUD(.aware)
        settle(1.7)
        XCTAssertTrue(controller.isNoiseHUDVisible, "Default feedback should remain visible for about two seconds")
        settle(0.45)
        XCTAssertFalse(controller.isNoiseHUDVisible)
        XCTAssertFalse(controller.statusButton.state == .on)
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
        XCTAssertTrue(controller.statusButton.state == .on)
        controller.showNoiseHUD(.active)
        XCTAssertFalse(controller.isNoiseHUDVisible)
        XCTAssertTrue(controller.isPopupVisible)
        controller.dismiss()
        XCTAssertFalse(controller.statusButton.state == .on)
    }
}
