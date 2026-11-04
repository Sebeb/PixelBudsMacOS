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
    func testRetainedUpdateReinstallAndUnreferencedLeftovers() async throws {
        let manager = try manager(), first = try package(), second = try package(2)
        try await manager.install(from: first, healthCheck: { _ in })
        try await manager.install(from: second, healthCheck: { _ in })
        try await manager.rollback(id: fixtureManifest().id, healthCheck: { _ in })
        let updated = try await manager.install(from: second, healthCheck: { _ in })
        XCTAssertEqual(updated.activeVersion, .init(2, 0, 0))
        XCTAssertEqual(updated.previousVersion, .init(1, 0, 0))
        try await manager.uninstall(id: fixtureManifest().id)
        let leftover = store.appendingPathComponent("Extensions/org.example.fixture/2.0.0/ManufacturerSupport.app")
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try Data("stale".utf8).write(to: leftover.appendingPathComponent("garbage"))
        let restored = try await manager.install(from: second, healthCheck: { _ in })
        XCTAssertEqual(restored.activeVersion, .init(2, 0, 0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.appendingPathComponent("garbage").path))
        try await manager.uninstall(id: fixtureManifest().id)
        do { try await manager.install(from: first, healthCheck: { _ in }); XCTFail("Downgrade") }
        catch { XCTAssertEqual(error as? InstallationError, .downgradeDenied) }
        try await manager.install(from: second, healthCheck: { _ in })
    }
    func testInspectionKeepsBrokenRecordsAndValidBundlesIndependent() async throws {
        let manager = try manager(), first = try package(), second = try package(2)
        try await manager.install(from: first, healthCheck: { _ in })
        var other = fixtureManifest(); other.id = "org.example.other"
        try JSONEncoder().encode(other).write(to: second.appendingPathComponent(BundleValidator.manifestPath))
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": other.id, "CFBundleExecutable": other.executable, "CFBundlePackageType": "APPL"], format: .xml, options: 0).write(to: second.appendingPathComponent("Contents/Info.plist"))
        try await manager.install(from: second, healthCheck: { _ in })
        let broken = try await manager.activeBundle(id: fixtureManifest().id)
        try FileManager.default.removeItem(at: broken.url)
        let inspections = await manager.inspections()
        XCTAssertEqual(inspections.count, 2)
        XCTAssertEqual(inspections.first { $0.record.id == fixtureManifest().id }?.issue, .missing)
        XCTAssertEqual(inspections.first { $0.record.id == fixtureManifest().id }?.record.lastKnownManifest?.name, "Fixture")
        let valid = try await manager.installedBundles()
        XCTAssertEqual(valid.map { $0.manifest.id }, [other.id])
        let revoked = try ExtensionManager(root: store, compatibility: compatibility, trust: RejectTrust())
        let revokedRows = await revoked.inspections()
        XCTAssertEqual(revokedRows.first { $0.record.id == other.id }?.issue, .untrusted)
        let incompatible = try ExtensionManager(root: store, compatibility: .init(version: .init(0, 0, 0), osVersion: .init(14, 0, 0), architecture: "arm64"), trust: DeveloperFixtureTrust(allowedRoots: [directory]))
        let oldHostRows = await incompatible.inspections()
        XCTAssertEqual(oldHostRows.first { $0.record.id == other.id }?.issue, .incompatible)
        try await manager.uninstall(id: fixtureManifest().id)
    }
    func testLegacyRegistryWithoutDisplayManifestStillLoads() async throws {
        let manager = try manager()
        try await manager.install(from: package(), healthCheck: { _ in })
        let url = store.appendingPathComponent("ExtensionRegistry/registry.json")
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        var records = json["records"] as! [String: [String: Any]]
        records[fixtureManifest().id]?.removeValue(forKey: "lastKnownManifest")
        json["records"] = records
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let restored = try self.manager()
        let rows = await restored.inspections()
        XCTAssertNil(rows[0].record.lastKnownManifest)
        XCTAssertNotNil(rows[0].bundle)
    }
    func testPreflightRejectsBeforePrepareAndBindsStagedMetadata() async throws {
        let manager = try manager(), first = try package()
        let calls = PrepareCounter()
        var wrong = fixtureManifest(); wrong.name = "Changed"
        do {
            try await manager.install(from: first, expectedManifest: wrong, prepareActivation: { _ in await calls.increment() }, healthCheck: { _ in })
            XCTFail("Metadata mismatch")
        } catch {}
        let rejected = try ExtensionManager(root: directory.appendingPathComponent("denied"), compatibility: compatibility, trust: RejectTrust())
        do {
            try await rejected.install(from: first, expectedManifest: nil, prepareActivation: { _ in await calls.increment() }, healthCheck: { _ in })
            XCTFail("Untrusted package")
        } catch {}
        let before = await calls.value
        XCTAssertEqual(before, 0)
        let installed = try await manager.install(from: first, expectedManifest: fixtureManifest(), prepareActivation: { expected in
            await calls.increment()
            var changed = expected; changed.name = "Replaced source"
            try JSONEncoder().encode(changed).write(to: first.appendingPathComponent(BundleValidator.manifestPath))
        }, healthCheck: { _ in })
        XCTAssertEqual(installed.lastKnownManifest?.name, "Fixture")
        let after = await calls.value
        XCTAssertEqual(after, 1)
        do {
            try await manager.install(from: first, expectedManifest: nil, prepareActivation: { _ in await calls.increment() }, healthCheck: { _ in })
            XCTFail("Already active")
        } catch { XCTAssertEqual(error as? InstallationError, .alreadyInstalled) }
        let final = await calls.value
        XCTAssertEqual(final, 1)
    }
    func testStagedMutationDuringPrepareCannotActivateChangedMetadata() async throws {
        let manager = try manager(), first = try package(), second = try package(2)
        try await manager.install(from: first, healthCheck: { _ in })
        let staging = store.appendingPathComponent(".staging")
        do {
            try await manager.install(from: second, expectedManifest: nil, prepareActivation: { _ in
                let directories = try FileManager.default.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
                let stagedManifest = try XCTUnwrap(directories.first).appendingPathComponent("ManufacturerSupport.app/" + BundleValidator.manifestPath)
                var changed = try JSONDecoder().decode(ExtensionManifest.self, from: Data(contentsOf: stagedManifest))
                changed.name = "Unexpected replacement"
                try JSONEncoder().encode(changed).write(to: stagedManifest)
            }, healthCheck: { _ in XCTFail("Changed staged package must not execute") })
            XCTFail("Changed metadata activated")
        } catch {
            guard case .invalidBundle = error as? InstallationError else { return XCTFail("Unexpected error: \(error)") }
        }
        let active = try await manager.activeBundle(id: fixtureManifest().id)
        XCTAssertEqual(active.manifest.version, .init(1, 0, 0))
        let record = await manager.records().first
        XCTAssertNil(record?.previousVersion)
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
        XCTAssertThrowsError(try ReleaseBundleTrust(approvedPublisherTeams: ["fixture": "ABCDEFGHIJ"],
            approvedExtensionPublishers: [:]).verify(validated)) { error in
            XCTAssertEqual(error as? InstallationError, .signatureRejected,
                           "An approved publisher may introduce an extension ID, but still needs its real release signature")
        }
        XCTAssertThrowsError(try ReleaseBundleTrust(approvedPublisherTeams: ["fixture": "ABCDEFGHIJ"],
            approvedExtensionPublishers: [manifest.id: "different.publisher"]).verify(validated)) { error in
            XCTAssertEqual(error as? InstallationError, .untrustedPublisher)
        }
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

private struct RejectTrust: BundleTrustVerifier {
    func verify(_ bundle: ValidatedBundle) throws { throw InstallationError.signatureRejected }
}
private actor PrepareCounter {
    var value = 0
    func increment() { value += 1 }
}
