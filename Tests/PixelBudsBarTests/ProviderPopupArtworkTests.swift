import XCTest
import SwiftUI
import HeadphoneCore
@testable import PixelBudsBar

@MainActor
final class ProviderPopupArtworkTests: XCTestCase {
    func testNativeProviderPopupArtwork() async throws {
        guard let resourcePath = ProcessInfo.processInfo.environment["PROVIDER_POPUP_RESOURCES"],
              let output = ProcessInfo.processInfo.environment["PROVIDER_POPUP_EVIDENCE"] else {
            throw XCTSkip("Set provider popup resource and evidence paths for native artwork fixtures")
        }
        _ = NSApplication.shared
        let resources = URL(fileURLWithPath: resourcePath)
        let manifest = try JSONDecoder().decode(ExtensionManifest.self,
            from: Data(contentsOf: resources.appendingPathComponent("extension-manifest.json")))
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        for declaredProfile in manifest.models where !declaredProfile.components.isEmpty {
            var profile = declaredProfile
            if profile.id == ProcessInfo.processInfo.environment["PROVIDER_POPUP_NOISE_FIXTURE_PROFILE"] {
                // Exercise the four-mode contract independently of hardware availability.
                profile.features = [.init(id: CommonFeature.noiseControl, name: "Noise control", verification: .experimental,
                    access: .readWrite, editor: .choice, noiseModes: [
                        .init(id: "off", name: "Off", category: "off"),
                        .init(id: "noiseCancelling", name: "Noise cancelling", category: "cancellation"),
                        .init(id: "windNoiseReduction", name: "Wind noise reduction", category: "cancellation"),
                        .init(id: "ambient", name: "Ambient sound", category: "transparency")])]
            }
            let states = profile.components.enumerated().map { index, component in
                ComponentState(id: component.id, batteryPercent: [100, 5, 65][index % 3], charging: index == 2)
            }
            let modes = profile.features.first { $0.id == CommonFeature.noiseControl }?.noiseModes ?? []
            let value = DeviceSnapshot(context: .init(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture"),
                profile: profile, revision: 1, components: states,
                features: modes.first.map { [.init(id: CommonFeature.noiseControl, value: .choice($0.id), availability: .ready)] } ?? [])
            let selected = modes.first.map { NoiseMode(id: $0.id, name: $0.name, category: $0.category) } ?? .unknown
            let live = BudsViewModel.BudsSnapshot(neutral: value, resourcesURL: resources,
                model: PresentationModel(profile: profile), updatedAt: Date(), leftBattery: 0, leftCharging: false,
                rightBattery: 0, rightCharging: false, caseBattery: 0, caseChargingKnown: false, caseCharging: false,
                leftInCase: false, rightInCase: false, anc: selected, deviceName: profile.name, supportsAdaptiveAnc: false)
            let presentation = PopupPresentation(snapshot: live, retained: nil, connection: .connected, resourcesURL: resources)
            for dark in [false, true] {
                let host = NSHostingView(rootView: PopupContentView(presentation: presentation)
                    .background(Color(nsColor: .windowBackgroundColor)))
                let size = host.fittingSize
                host.sizingOptions = []
                XCTAssertEqual(size.width, PopupArtworkLayout.popupWidth)
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.setContentSize(size)
                window.center(); window.orderFrontRegardless()
                try await Task.sleep(for: .milliseconds(150))
                host.layoutSubtreeIfNeeded()
                let capture = Process()
                capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-o", "-l", String(window.windowNumber),
                    URL(fileURLWithPath: output).appendingPathComponent("\(profile.id)-\(dark ? "dark" : "light").png").path]
                try capture.run(); capture.waitUntilExit()
                XCTAssertEqual(capture.terminationStatus, 0)
                window.close()
            }
        }
    }
}
