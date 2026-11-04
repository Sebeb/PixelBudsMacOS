import XCTest
import HeadphoneCore
import ExtensionRuntime
@testable import PixelBudsBar

@MainActor
final class ExtensionHostTests: XCTestCase {
    func testSeedActivationDisableUninstallAndRestartRespectRegistry() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let seeds = root.appendingPathComponent("seeds"), available = root.appendingPathComponent("available")
        let seed = try package(in: seeds)
        _ = try package(in: available)
        let config = configuration(root: root, seeds: seeds, available: available)
        let suite = "ExtensionHostTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = BudsViewModel(defaults: defaults, discoverDevices: { [] }, inventory: { [] })
        let host = ExtensionHost()
        await host.start(model: model, configuration: config)
        XCTAssertNil(host.startupError)
        XCTAssertEqual(model.providers.map(\.manifest.id), ["org.example.fixture"])
        XCTAssertNotEqual(model.providers.first?.executableURL, seed.appendingPathComponent("Contents/MacOS/Fixture"))
        let management = try XCTUnwrap(host.management)
        await management.setEnabled(false, id: "org.example.fixture")
        XCTAssertTrue(model.providers.isEmpty)
        let disabledRestart = ExtensionHost()
        await disabledRestart.start(model: model, configuration: config)
        XCTAssertEqual(disabledRestart.management?.rows.first?.status, "Disabled")
        XCTAssertTrue(model.providers.isEmpty)
        await disabledRestart.management?.uninstall(id: "org.example.fixture")
        let removedRestart = ExtensionHost()
        await removedRestart.start(model: model, configuration: config)
        XCTAssertEqual(removedRestart.management?.rows.first?.status, "Removed")
        XCTAssertTrue(model.providers.isEmpty)
    }

    func testInvalidCandidateDoesNotHideHealthySeedOrCreateSession() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let seeds = root.appendingPathComponent("seeds"), available = root.appendingPathComponent("available")
        _ = try package(in: seeds)
        try FileManager.default.createDirectory(at: available.appendingPathComponent("Broken.app"), withIntermediateDirectories: true)
        var opens = 0
        let suite = "ExtensionHostTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = BudsViewModel(defaults: defaults, discoverDevices: { [] }, inventory: { [] }, sessionOpen: { _, _, _, _ in
            opens += 1
            throw CancellationError()
        })
        let host = ExtensionHost()
        await host.start(model: model, configuration: configuration(root: root, seeds: seeds, available: available))
        XCTAssertEqual(host.management?.rows.count, 1)
        XCTAssertEqual(model.providers.count, 1)
        XCTAssertNotNil(host.startupError)
        XCTAssertEqual(opens, 0)
    }

    func testEmptyInstalledRegistryDoesNotListUnrelatedPairedDevices() {
        let suite = "ExtensionHostTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = BudsViewModel(defaults: defaults, discoverDevices: {
            [.init(id: "other", name: "Unrelated speaker", model: .unknown, connected: true)]
        }, inventory: { [] })
        model.replaceProviders([])
        XCTAssertTrue(model.pairedDevices.isEmpty)
        XCTAssertNil(model.selectedDeviceID)
    }

    func testStartupCanRetryAfterRegistryRepair() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let seeds = root.appendingPathComponent("seeds"), available = root.appendingPathComponent("available")
        _ = try package(in: seeds)
        let config = configuration(root: root, seeds: seeds, available: available)
        let registry = config.root.appendingPathComponent("ExtensionRegistry/registry.json")
        try FileManager.default.createDirectory(at: registry.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: registry)
        let suite = "ExtensionHostTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = BudsViewModel(defaults: defaults, discoverDevices: { [] }, inventory: { [] })
        let host = ExtensionHost()
        await host.start(model: model, configuration: config)
        XCTAssertNil(host.management)
        XCTAssertNotNil(host.startupError)
        try FileManager.default.removeItem(at: registry)
        await host.retry()
        XCTAssertNil(host.startupError)
        XCTAssertEqual(host.management?.rows.first?.status, "Installed")
    }

    private func configuration(root: URL, seeds: URL, available: URL) -> ProviderHostConfiguration {
        .init(root: root.appendingPathComponent("store"), seedDirectory: seeds, availableDirectories: [seeds, available],
              compatibility: .init(version: .init(1, 0, 0), osVersion: .init(14, 0, 0), architecture: "arm64"),
              trust: DeveloperFixtureTrust(allowedRoots: [root]))
    }
    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ExtensionHost-\(UUID())").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    private func package(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("Fixture.app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        let manifest = ExtensionManifest(id: "org.example.fixture", publisherID: "fixture", name: "Fixture", version: .init(1, 0, 0), executable: "Fixture", models: [])
        try JSONEncoder().encode(manifest).write(to: url.appendingPathComponent(BundleValidator.manifestPath))
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": manifest.id, "CFBundleExecutable": "Fixture", "CFBundlePackageType": "APPL"], format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ExtensionFixture")
        try FileManager.default.copyItem(at: executable, to: url.appendingPathComponent("Contents/MacOS/Fixture"))
        return url
    }
}
