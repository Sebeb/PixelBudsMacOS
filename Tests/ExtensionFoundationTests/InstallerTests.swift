import XCTest
import CryptoKit
import HeadphoneCore
import ExtensionRuntime

final class InstallerTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }
    private var store: URL { directory.appendingPathComponent("store") }
    private func manager() throws -> ExtensionManager {
        try ExtensionManager(root: store, compatibility: compatibility, trust: DeveloperFixtureTrust(allowedRoots: [directory]))
    }
    private func package(_ version: Int = 1) throws -> URL {
        let bundle = directory.appendingPathComponent("Fixture\(version).app")
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        var manifest = fixtureManifest(); manifest.version = .init(version, 0, 0)
        try JSONEncoder().encode(manifest).write(to: bundle.appendingPathComponent(BundleValidator.manifestPath))
        let info = ["CFBundleIdentifier": manifest.id, "CFBundleExecutable": manifest.executable, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let helper = Bundle(for: ContractTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ExtensionFixture")
        try FileManager.default.copyItem(at: helper, to: bundle.appendingPathComponent("Contents/MacOS/Fixture"))
        return bundle
    }
    func testInstallRealHandshakeDisableReloadUninstallRetainsDataAndChoice() async throws {
        let manager = try manager()
        let package = try package()
        let record = try await manager.install(from: package)
        XCTAssertEqual(record.activeVersion, .init(1, 0, 0))
        let installed = try await manager.activeBundle(id: record.id)
        XCTAssertTrue(installed.url.path.hasPrefix(store.path + "/Extensions/"))
        let history = store.appendingPathComponent("DeviceHistory/test.json")
        let data = store.appendingPathComponent("ExtensionData/preferences.json")
        try Data("history".utf8).write(to: history); try Data("settings".utf8).write(to: data)
        try await manager.setEnabled(false, id: record.id)
        let reloaded = try self.manager()
        let rows = await reloaded.records()
        XCTAssertFalse(rows[0].enabled)
        let disabledBundles = try await reloaded.installedBundles()
        XCTAssertEqual(disabledBundles.map { $0.manifest.id }, [record.id])
        let observed42 = await reloaded.shouldInstallSeed(fixtureManifest())
        XCTAssertFalse(observed42)
        try await reloaded.uninstall(id: record.id)
        XCTAssertEqual(try Data(contentsOf: history), Data("history".utf8))
        XCTAssertEqual(try Data(contentsOf: data), Data("settings".utf8))
        let afterRemoval = try self.manager()
        let removed = await afterRemoval.records()
        XCTAssertTrue(removed[0].removed)
        let observed49 = await afterRemoval.shouldInstallSeed(fixtureManifest())
        XCTAssertFalse(observed49)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.url.path))
    }
    func testFailedActivationPreservesRegistryAndExplicitRollback() async throws {
        let manager = try manager()
        let first = try package(), second = try package(2)
        try await manager.install(from: first)
        do {
            try await manager.install(from: second) { _ in throw TestFailure.activation }
            XCTFail("Expected failed activation")
        } catch { XCTAssertTrue(error is TestFailure) }
        let observed60 = try await manager.activeBundle(id: fixtureManifest().id).manifest.version
        XCTAssertEqual(observed60, .init(1, 0, 0))
        try await manager.install(from: second) { _ in }
        let observed62 = try await manager.activeBundle(id: fixtureManifest().id).manifest.version
        XCTAssertEqual(observed62, .init(2, 0, 0))
        try await manager.rollback(id: fixtureManifest().id)
        let observed64 = try await manager.activeBundle(id: fixtureManifest().id).manifest.version
        XCTAssertEqual(observed64, .init(1, 0, 0))
        let third = try package(3)
        try await manager.setEnabled(false, id: fixtureManifest().id)
        let updated = try await manager.install(from: third) { _ in }
        XCTAssertFalse(updated.enabled)
    }
    func testTraversalSymlinkEscapeAndUnsignedReleaseRejection() throws {
        let bundle = try package()
        var manifest = fixtureManifest(); manifest.executable = "../Resources/payload"
        try JSONEncoder().encode(manifest).write(to: bundle.appendingPathComponent(BundleValidator.manifestPath))
        XCTAssertThrowsError(try BundleValidator.validate(bundle, compatibility: compatibility))
        manifest = fixtureManifest()
        try JSONEncoder().encode(manifest).write(to: bundle.appendingPathComponent(BundleValidator.manifestPath))
        let outside = directory.appendingPathComponent("outside")
        try Data("outside".utf8).write(to: outside)
        let link = bundle.appendingPathComponent("Contents/Resources/escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertThrowsError(try BundleValidator.validate(bundle, compatibility: compatibility))
        try FileManager.default.removeItem(at: link)
        let validated = try BundleValidator.validate(bundle, compatibility: compatibility)
        XCTAssertThrowsError(try ReleaseBundleTrust(approvedPublisherTeams: ["fixture": "NOT_A_TEAM"],
            approvedExtensionPublishers: [manifest.id: "fixture"]).verify(validated))
        XCTAssertThrowsError(try DeveloperFixtureTrust(allowedRoots: [directory.appendingPathComponent("other")]).verify(validated))
    }
    func testCrashRecoveryRemovesUncommittedVersionAndStaging() async throws {
        let manager = try manager()
        try await manager.install(from: package())
        let orphan = store.appendingPathComponent("Extensions/org.example.fixture/2.0.0")
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        try Data("orphan".utf8).write(to: orphan.appendingPathComponent("marker"))
        let journal: [String: Any] = ["extensionID": "org.example.fixture", "version": ["major": 2, "minor": 0, "patch": 0]]
        try JSONSerialization.data(withJSONObject: journal).write(to: store.appendingPathComponent("ExtensionRegistry/journal.json"))
        try Data("incomplete".utf8).write(to: store.appendingPathComponent(".staging/incomplete"))
        let recovered = try self.manager()
        let observed98 = try await recovered.activeBundle(id: "org.example.fixture").manifest.version
        XCTAssertEqual(observed98, .init(1, 0, 0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: store.appendingPathComponent(".staging").path).isEmpty)
    }
    func testSignedCatalogOfflineReplayAndVerifiedPackageUpdate() async throws {
        let bundle = try package()
        let key = Curve25519.Signing.PrivateKey()
        let authenticator = Ed25519CatalogAuthenticator(trustedKeys: ["test": key.publicKey.rawRepresentation])
        let release = CatalogRelease(extensionID: fixtureManifest().id, publisherID: "fixture", version: .init(1, 0, 0),
                                     bundleSHA256: try BundleDigest.sha256(bundle), manifest: fixtureManifest())
        func signed(_ sequence: UInt64) throws -> SignedCatalog {
            let payload = try JSONEncoder().encode(ExtensionCatalog(sequence: sequence, expiresAt: Date().addingTimeInterval(3600), releases: [release]))
            return SignedCatalog(keyID: "test", payload: payload, signature: try key.signature(for: payload))
        }
        let cache = directory.appendingPathComponent("catalog.json")
        let catalog = CatalogStore(cacheURL: cache, source: StaticSource(document: try signed(2)), authenticator: authenticator)
        let verified = try await catalog.refresh()
        let manager = try manager()
        let record = try await manager.update(from: bundle, release: verified.release(extensionID: release.extensionID, version: release.version))
        XCTAssertEqual(record.activeVersion, release.version)
        let offline = CatalogStore(cacheURL: cache, authenticator: authenticator)
        let observed119 = try await offline.cached()
        XCTAssertNotNil(observed119)
        do { _ = try await offline.refresh(); XCTFail("No configured feed") }
        catch { XCTAssertEqual(error as? InstallationError, .catalogUnavailable) }
        let replay = CatalogStore(cacheURL: cache, source: StaticSource(document: try signed(1)), authenticator: authenticator)
        do { _ = try await replay.refresh(); XCTFail("Replay") }
        catch { XCTAssertEqual(error as? InstallationError, .downgradeDenied) }
        var tampered = try signed(3); tampered.payload.append(0)
        XCTAssertThrowsError(try authenticator.authenticate(tampered))
        try Data("tamper".utf8).write(to: bundle.appendingPathComponent("Contents/Resources/extra"))
        do { _ = try await manager.update(from: bundle, release: verified.release(extensionID: release.extensionID, version: release.version)); XCTFail("Tamper") }
        catch { XCTAssertEqual(error as? InstallationError, .signatureRejected) }
    }
}
private enum TestFailure: Error { case activation }
private struct StaticSource: CatalogSource {
    let document: SignedCatalog
    func fetch() async throws -> SignedCatalog { document }
}
