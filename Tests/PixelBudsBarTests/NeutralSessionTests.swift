import XCTest
import HeadphoneCore
import ExtensionProtocol
@testable import PixelBudsBar

@MainActor
final class NeutralSessionTests: XCTestCase {
    func testAutomaticConnectionABAReplacesChildSessionAndUninstallPreparationClosesIt() async throws {
        let suite = "NeutralSessions.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let devices = [DeviceIdentity(id: "A", name: "Personal A", manufacturerID: "fixture"),
                       DeviceIdentity(id: "B", name: "Personal B", manufacturerID: "fixture")]
        let profile = ModelProfile(id: "fixture.headset", manufacturer: "Fixture", name: "Test Headset", verification: .untested,
            components: [.init(id: "headset", role: .headset, name: "Headset")], features: [])
        let manifest = ExtensionManifest(id: "org.example.fixture", publisherID: "fixture", name: "Fixture", version: .init(1,0,0),
            executable: "Fixture", models: [profile], matchingRules: [.init(modelID: profile.id, manufacturerID: "fixture")])
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ExtensionFixture")
        let provider = InstalledProvider(manifest: manifest, executableURL: executable, resourcesURL: executable.deletingLastPathComponent())
        var connected: Set<String> = ["A"]
        var opened: [SessionContext] = []
        var children: [BudsConnection] = []
        let model = BudsViewModel(defaults: defaults, discoverDevices: {
            devices.map { .init(id: $0.id, name: $0.name, model: PresentationModel(profile: profile), connected: connected.contains($0.id)) }
        }, inventory: { devices }, sessionOpen: { device, provider, modelID, explicit in
            XCTAssertFalse(explicit)
            let result = try await BudsConnection.open(device: device, provider: provider, modelID: modelID, explicitlyConnect: explicit)
            opened.append(result.0.context)
            children.append(result.0)
            return result
        })
        model.replaceProviders([provider])
        model.acquireConnection()
        defer { model.releaseConnection() }
        try await ready(model)
        let first = try XCTUnwrap(model.snapshot?.neutral?.context)
        XCTAssertEqual(model.snapshot?.deviceName, "Personal A")
        XCTAssertEqual(model.snapshot?.neutral?.components.first?.batteryPercent, 0)
        // An editor callback may enqueue work just before the selected device changes.
        model.setFeature(.init(id: "fixture.equalizer", name: "EQ", verification: .experimental,
                               access: .readWrite, editor: .equalizer), value: .equalizer(["band": 1]))
        connected.insert("B")
        model.deviceDidConnect("B")
        try await ready(model)
        XCTAssertEqual(model.snapshot?.neutral?.context.deviceID, "B")
        XCTAssertNil(model.lastWriteError, "A queued old-device edit must be discarded before replacement dispatch")
        model.setFeature(.init(id: "fixture.equalizer", name: "EQ", verification: .experimental,
                               access: .readWrite, editor: .equalizer), value: .equalizer(["band": 2]), context: first)
        await Task.yield()
        XCTAssertNil(model.lastWriteError, "A late callback from the displayed old session must also be discarded")
        connected.remove("A")
        model.refreshPairedDevices()
        connected.insert("A")
        model.deviceDidConnect("A")
        try await ready(model)
        let final = try XCTUnwrap(model.snapshot?.neutral?.context)
        XCTAssertEqual(final.deviceID, "A")
        XCTAssertNotEqual(first.sessionID, final.sessionID)
        XCTAssertNotEqual(first.instanceID, final.instanceID)
        XCTAssertEqual(opened.map(\.deviceID), ["A", "B", "A"])
        XCTAssertFalse(children[0].process.isRunning)
        XCTAssertFalse(children[1].process.isRunning)
        await model.prepareProviderChange(manifest.id)
        XCTAssertNil(model.snapshot)
        XCTAssertEqual(model.connectionState, .idle)
        do { _ = try await model.dispatch(.find(componentIDs: ["headset"], active: true)); XCTFail("Cache cannot authorize a live command") } catch {}
        XCTAssertNotNil(model.lastKnown?.neutral)
        model.forceReconnect()
        model.connectSelectedDevice()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(opened.count, 3, "Provider preparation must fence reconnects until registry replacement")
        XCTAssertEqual(model.connectionState, .idle)
    }
    private func ready(_ model: BudsViewModel) async throws {
        for _ in 0..<200 {
            if model.connectionState == .connected { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Fixture session failed to become ready: \(model.connectionState)")
    }
}
