import XCTest
import SwiftUI
import HeadphoneCore
@testable import PixelBudsBar

@MainActor
final class NeutralPresentationTests: XCTestCase {
    private func headset() -> DeviceSnapshot {
        let profile = ModelProfile(id: "fixture.headset", manufacturer: "Fixture", name: "Studio Headset", verification: .untested,
            components: [.init(id: "headset", role: .headset, name: "Headset")], features: [
                .init(id: CommonFeature.noiseControl, name: "Noise Control", verification: .experimental, access: .readWrite, editor: .choice,
                    choices: [.init(id: "wind", name: "Wind Reduction")], noiseModes: [.init(id: "wind", name: "Wind Reduction", category: "wind")]),
                .init(id: CommonFeature.equalizer, name: "Equalizer", verification: .experimental, access: .readWrite, editor: .equalizer,
                    eqBands: [.init(id: "sub", name: "Sub", frequencyHz: 40, gain: .init(minimum: -12, maximum: 12, step: 0.5, unit: "dB")),
                              .init(id: "air", name: "Air", frequencyHz: 12000, gain: .init(minimum: -8, maximum: 8, step: 0.25, unit: "dB"))]),
                .init(id: "fixture.headset.wind", name: "Wind Filter", verification: .untested, access: .readOnly, editor: .toggle)])
        return DeviceSnapshot(context: .init(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture"), profile: profile, revision: 1,
            components: [.init(id: "headset", batteryPercent: 0, charging: nil, wearing: nil)],
            features: [.init(id: CommonFeature.noiseControl, value: .choice("wind"), availability: .ready),
                       .init(id: CommonFeature.equalizer, value: .equalizer(["sub": 4, "air": -2]), availability: .ready)])
    }
    func testSingleHeadsetUsesItsTopologyAndVendorNoiseMode() {
        let value = headset()
        var live = BudsViewModel.BudsSnapshot(updatedAt: Date(), leftBattery: 0, leftCharging: false,
            rightBattery: 0, rightCharging: false, caseBattery: 0, caseChargingKnown: false, caseCharging: false,
            leftInCase: false, rightInCase: false, anc: .init(id: "wind", name: "Wind Reduction", category: "wind"),
            deviceName: "Personal Studio", supportsAdaptiveAnc: false)
        live.neutral = value
        let presentation = PopupPresentation(snapshot: live, retained: nil, connection: .connected)
        XCTAssertEqual(presentation.components.count, 1)
        XCTAssertEqual(presentation.components.first?.kind, .headset)
        XCTAssertEqual(presentation.components.first?.percent, 0)
        XCTAssertEqual(presentation.modes.map(\.id), ["wind"])
        XCTAssertEqual(presentation.selectedAnc?.id, "wind")
        XCTAssertTrue(presentation.ancEnabled)
        XCTAssertFalse(live.bothInCase)
        XCTAssertTrue(presentation.components[0].image.isValid)
    }
    func testProviderNoiseChoicesRetainIdentityLabelsSelectionAndVisibleGlyphs() throws {
        let descriptors: [NoiseModeDescriptor] = [
            .init(id: "off", name: "Off", category: "off"),
            .init(id: "noiseCancelling", name: "Noise cancelling", category: "cancellation"),
            .init(id: "windNoiseReduction", name: "Wind noise reduction", category: "cancellation"),
            .init(id: "ambient", name: "Ambient sound", category: "transparency")]
        var value = headset()
        value.profile.features[0].noiseModes = descriptors
        for descriptor in descriptors {
            value.features[0].value = .choice(descriptor.id)
            // Retained presentation uses the same reported choice and profile as live state.
            let retained = BudsDisplayState(neutral: value, deviceID: "fixture", deviceName: "Headset",
                model: PresentationModel(profile: value.profile))
            let selected = try XCTUnwrap(retained.anc)
            var live = BudsViewModel.BudsSnapshot(updatedAt: Date(), leftBattery: 80, leftCharging: false,
                rightBattery: 0, rightCharging: false, caseBattery: 0, caseChargingKnown: false, caseCharging: false,
                leftInCase: false, rightInCase: false, anc: selected,
                deviceName: "Headset", supportsAdaptiveAnc: false)
            live.neutral = value
            let presentation = PopupPresentation(snapshot: live, retained: retained, connection: .connected)
            XCTAssertEqual(Set(presentation.modes.map(\.id)).count, 4)
            XCTAssertEqual(presentation.modes.map(\.name), descriptors.map(\.name))
            XCTAssertEqual(presentation.selectedAnc?.id, descriptor.id)
            XCTAssertEqual(presentation.modes.filter { $0 == presentation.selectedAnc }.count, 1)
            let glyph = try XCTUnwrap(NoiseControlIcon.image(for: selected))
            XCTAssertTrue(glyph.isTemplate)
            XCTAssertEqual(glyph.size, NSSize(width: 18, height: 18))
            let status = StatusDisplay.image(components: [], mode: .hidden,
                noiseState: selected, showNoiseIcon: true, showDeviceIcons: false)
            XCTAssertEqual(status.size.width, StatusDisplay.noiseWidth)
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(status.cgImage(forProposedRect: nil, context: nil, hints: nil)))
            XCTAssertTrue((0..<bitmap.pixelsWide).contains { x in
                (0..<bitmap.pixelsHigh).contains { bitmap.colorAt(x: x, y: $0)!.alphaComponent > 0.5 }
            }, descriptor.name)
            let pending = descriptors.first { $0.id != descriptor.id }!
            let pendingMode = NoiseMode(id: pending.id, name: pending.name, category: pending.category)
            let queued = PopupPresentation(snapshot: live, retained: retained, connection: .connected, pendingAnc: pendingMode)
            XCTAssertEqual(queued.selectedAnc, pendingMode)
            XCTAssertEqual(live.anc, selected, "A pending choice must not replace the device report")
        }
    }

    func testFindUsesProviderComponentIDsAndUnknownStateDoesNotClaimRinging() {
        var value = headset()
        value.profile.components = [.init(id: "a", role: .headset, name: "Speaker"), .init(id: "b", role: .other, name: "Speaker")]
        value.profile.features.append(.init(id: CommonFeature.find, name: "Find", verification: .experimental,
            access: .writeOnly, editor: .action, componentIDs: ["a", "b"]))
        value.features.append(.init(id: CommonFeature.find, value: .choices(["b"]), availability: .ready))
        var live = BudsViewModel.BudsSnapshot(updatedAt: Date(), leftBattery: 0, leftCharging: false,
            rightBattery: 0, rightCharging: false, caseBattery: 0, caseChargingKnown: false, caseCharging: false,
            leftInCase: false, rightInCase: false, anc: .unknown, deviceName: "Fixture", supportsAdaptiveAnc: false)
        live.neutral = value; live.canRingBuds = true
        var presentation = PopupPresentation(snapshot: live, retained: nil, connection: .connected)
        XCTAssertEqual(presentation.components.map(\.id), ["a", "b"])
        XCTAssertTrue(presentation.isRinging)
        value.features[value.features.count - 1].value = nil
        live.neutral = value
        presentation = PopupPresentation(snapshot: live, retained: nil, connection: .connected)
        XCTAssertFalse(presentation.isRinging)
    }
    func testVariableEQNativeLayoutAndOptionalFixtureRender() throws {
        let value = headset()
        let descriptor = try XCTUnwrap(value.profile.features.first { $0.id == CommonFeature.equalizer })
        XCTAssertEqual(descriptor.eqBands.count, 2)
        var writes = 0
        let editor = NativeFeatureEditor(descriptor: descriptor,
            state: value.features.first { $0.id == descriptor.id }, connected: true, write: { _ in writes += 1 })
            .padding(20).frame(width: 560).background(Color(nsColor: .windowBackgroundColor))
        let host = NSHostingView(rootView: editor)
        XCTAssertGreaterThan(host.fittingSize.height, 70)
        XCTAssertEqual(writes, 0, "Rendering controls must never issue device writes")
        if let directory = ProcessInfo.processInfo.environment["NEUTRAL_FIXTURE_DIRECTORY"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            let renderer = ImageRenderer(content: editor)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage)
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("variable-eq.png"))
        }
    }
}
