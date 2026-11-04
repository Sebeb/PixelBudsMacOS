import XCTest
import HeadphoneCore
import ExtensionRuntime

final class UninstallTransactionTests: XCTestCase {
    private var directory: URL!
    private var store: URL { directory.appendingPathComponent("store") }
    private var providerDirectory: URL { store.appendingPathComponent("Extensions/" + fixtureManifest().id) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func manager() throws -> ExtensionManager {
        try ExtensionManager(root: store, compatibility: compatibility, trust: DeveloperFixtureTrust(allowedRoots: [directory]))
    }
    private func installFixture(_ manager: ExtensionManager) async throws {
        let bundle = directory.appendingPathComponent("Fixture.app")
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        let manifest = fixtureManifest()
        try JSONEncoder().encode(manifest).write(to: bundle.appendingPathComponent(BundleValidator.manifestPath))
        let info = ["CFBundleIdentifier": manifest.id, "CFBundleExecutable": manifest.executable, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let helper = Bundle(for: ContractTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ExtensionFixture")
        try FileManager.default.copyItem(at: helper, to: bundle.appendingPathComponent("Contents/MacOS/Fixture"))
        _ = try await manager.install(from: bundle) { _ in }
    }
    private func journal(_ stagedName: String) throws {
        let values = ["extensionID": fixtureManifest().id, "stagedName": stagedName]
        try JSONEncoder().encode(values).write(to: store.appendingPathComponent("ExtensionRegistry/uninstall-journal.json"))
    }

    func testRejectedUninstallDoesNotCommitRemoval() async throws {
        let manager = try manager()
        try await installFixture(manager)
        let saved = directory.appendingPathComponent("saved-provider")
        let outside = directory.appendingPathComponent("outside")
        try FileManager.default.moveItem(at: providerDirectory, to: saved)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: providerDirectory, withDestinationURL: outside)
        do { try await manager.uninstall(id: fixtureManifest().id); XCTFail("Unsafe path must fail") }
        catch { XCTAssertTrue(error is InstallationError) }
        let record = await manager.records().first
        XCTAssertEqual(record?.activeVersion, .init(1, 0, 0))
        XCTAssertEqual(record?.removed, false)
        XCTAssertEqual(record?.enabled, true)
        try FileManager.default.removeItem(at: providerDirectory)
        try FileManager.default.moveItem(at: saved, to: providerDirectory)
    }

    func testRegistryWriteFailureRestoresExecutableDirectory() async throws {
        let manager = try manager()
        try await installFixture(manager)
        let registry = store.appendingPathComponent("ExtensionRegistry/registry.json")
        try FileManager.default.removeItem(at: registry)
        try FileManager.default.createDirectory(at: registry, withIntermediateDirectories: true)
        do { try await manager.uninstall(id: fixtureManifest().id); XCTFail("Registry write must fail") }
        catch { }
        let bundle = try await manager.activeBundle(id: fixtureManifest().id)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: bundle.executableURL.path))
        let record = await manager.records().first
        XCTAssertEqual(record?.removed, false)
    }

    func testCrashBeforeRegistryCommitRestoresProvider() async throws {
        let manager = try manager()
        try await installFixture(manager)
        let stagedName = "uninstall-" + UUID().uuidString
        let staged = store.appendingPathComponent(".staging/" + stagedName)
        try journal(stagedName)
        try FileManager.default.moveItem(at: providerDirectory, to: staged)
        let recovered = try self.manager()
        let bundle = try await recovered.activeBundle(id: fixtureManifest().id)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: bundle.executableURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
    }

    func testCommittedRemovalDoesNotRestoreStagedProvider() async throws {
        let manager = try manager()
        try await installFixture(manager)
        let stagedName = "uninstall-" + UUID().uuidString
        let staged = store.appendingPathComponent(".staging/" + stagedName)
        let saved = directory.appendingPathComponent("saved")
        try FileManager.default.copyItem(at: providerDirectory, to: saved)
        try await manager.uninstall(id: fixtureManifest().id)
        try FileManager.default.moveItem(at: saved, to: staged)
        try journal(stagedName)
        let recovered = try self.manager()
        let record = await recovered.records().first
        XCTAssertEqual(record?.removed, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: providerDirectory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
    }
}
