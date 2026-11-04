import AppKit
import SwiftUI
import XCTest
import HeadphoneCore
@testable import PixelBudsBar

@MainActor
final class AudioSettingsNativeTests: XCTestCase {
    func testSettingDescriptionCaptions() async throws {
        guard let output = ProcessInfo.processInfo.environment["SETTING_DESCRIPTION_EVIDENCE"] else {
            throw XCTSkip("Set SETTING_DESCRIPTION_EVIDENCE for native caption fixtures")
        }
        _ = NSApplication.shared
        let toggle = FeatureDescriptor(id: "fixture.conversation", name: "Speak-to-Chat", verification: .experimental,
            access: .readWrite, editor: .toggle,
            summary: "Quiet your music and let surrounding sound in when you speak.")
        let preset = FeatureDescriptor(id: CommonFeature.equalizer, name: "Equalizer", verification: .experimental,
            access: .readWrite, editor: .equalizer, choices: [.init(id: "flat", name: "Flat")])
        let bass = FeatureDescriptor(id: "fixture.bass", name: "Clear Bass", verification: .experimental,
            access: .readWrite, editor: .number, range: .init(minimum: -10, maximum: 10, step: 1),
            summary: "Increase or reduce the bass in your audio.")
        let descriptors = [toggle, preset, bass]
        let values: [FeatureValue] = [.boolean(true), .choice("flat"), .number(3)]
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        for dark in [false, true] {
            let content = VStack(alignment: .leading, spacing: 20) {
                ForEach(Array(descriptors.enumerated()), id: \.element.id) { index, descriptor in
                    NativeFeatureEditor(descriptor: descriptor,
                        state: .init(id: descriptor.id, value: values[index], availability: .ready), connected: true) { _ in }
                }
                NativeFeatureEditor(descriptor: toggle,
                    state: .init(id: toggle.id, availability: .blocked(reason: "Switch to ambient sound first.")), connected: true) { _ in }
            }.padding(24).frame(width: 260).background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 440),
                styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            try await Task.sleep(for: .milliseconds(200))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: "\(output)/captions-\(dark ? "dark" : "light").png"))
            window.close()
        }
    }

    func testIntegratedAudioPaneWithSpectrum() async throws {
        guard let output = ProcessInfo.processInfo.environment["EQ_SETTINGS_EVIDENCE"] else {
            throw XCTSkip("Set EQ_SETTINGS_EVIDENCE for the integrated native Audio pane")
        }
        _ = NSApplication.shared
        let suite = "AudioSettings.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let frequencies = [400.0, 1000, 2500, 6300, 16000]
        let bands = frequencies.enumerated().map {
            EQBandDescriptor(id: "band\($0.offset)", name: $0.element < 1000 ? "400 Hz" : "\($0.element / 1000) kHz",
                frequencyHz: $0.element, gain: .init(minimum: -10, maximum: 10, step: 1, unit: "step"))
        }
        let preset = FeatureDescriptor(id: CommonFeature.equalizer, name: "Equalizer", verification: .experimental,
            access: .readWrite, editor: .equalizer, choices: [.init(id: "custom", name: "Custom")], section: .audio, groupID: CommonFeature.equalizer)
        let equalizer = FeatureDescriptor(id: "fixture.bands", name: "Custom equalizer", verification: .experimental,
            access: .readWrite, editor: .equalizer, eqBands: bands, section: .audio, groupID: CommonFeature.equalizer,
            summary: "Adjust the balance of bass, mids and treble.")
        let bass = FeatureDescriptor(id: "fixture.bass", name: "Clear Bass", verification: .experimental,
            access: .readWrite, editor: .number, range: .init(minimum: -10, maximum: 10, step: 1), section: .audio, groupID: CommonFeature.equalizer,
            summary: "Increase or reduce the bass in your audio.")
        let profile = ModelProfile(id: "fixture.headset", manufacturer: "Fixture", name: "Audio Fixture", verification: .untested,
            components: [.init(id: "headset", role: .headset, name: "Headset")], features: [preset, equalizer, bass])
        let manifest = ExtensionManifest(id: "org.example.fixture", publisherID: "fixture", name: "Fixture", version: .init(1, 0, 0),
            executable: "Fixture", models: [profile], matchingRules: [.init(modelID: profile.id, manufacturerID: "fixture")])
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ExtensionFixture")
        let provider = InstalledProvider(manifest: manifest, executableURL: executable, resourcesURL: executable.deletingLastPathComponent())
        let device = DeviceIdentity(id: "audio-fixture", name: "Audio Fixture", manufacturerID: "fixture")
        let model = BudsViewModel(defaults: defaults, discoverDevices: {
            [.init(id: device.id, name: device.name, model: PresentationModel(profile: profile), connected: true)]
        }, inventory: { [device] }, sessionOpen: { device, provider, modelID, explicit in
            let (connection, initial) = try await BudsConnection.open(device: device, provider: provider, modelID: modelID, explicitlyConnect: explicit)
            var state = initial
            state.profile = profile
            state.features = [.init(id: preset.id, value: .choice("custom"), availability: .ready),
                .init(id: equalizer.id, value: .equalizer(Dictionary(uniqueKeysWithValues: bands.enumerated().map { ($0.element.id, [2.0, -3, 4, 0, -2][$0.offset]) })), availability: .ready),
                .init(id: bass.id, value: .number(3), availability: .ready)]
            return (connection, state)
        })
        model.replaceProviders([provider])
        model.acquireConnection()
        defer { model.releaseConnection() }
        for _ in 0..<200 where model.snapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(model.snapshot)
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        for dark in [false, true] {
            let spectrum = OutputSpectrumMonitor(makeCapture: { SpectrumFixtureCapture() })
            spectrum.start()
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(spectrum.state, .running)
            let host = NSHostingView(rootView: SettingsView(model: model, loginItem: LoginItemManager(), tab: .audio, spectrumMonitor: spectrum))
            host.sizingOptions = []
            let size = NSSize(width: 600, height: 520)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.setContentSize(size)
            window.center(); window.orderFrontRegardless()
            try await Task.sleep(for: .milliseconds(200))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.size, size)
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), "\(output)/audio-\(dark ? "dark" : "light").png"]
            try capture.run(); capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
            window.close()
            spectrum.stop()
        }
    }
}

private final class SpectrumFixtureCapture: OutputSpectrumCapture {
    func start(deliver: @escaping @Sendable (Result<[Double], Error>) -> Void) async throws {
        deliver(.success((0..<64).map { 0.2 + 0.45 * abs(sin(Double($0) * 0.13)) }))
    }
    func stop() {}
}
