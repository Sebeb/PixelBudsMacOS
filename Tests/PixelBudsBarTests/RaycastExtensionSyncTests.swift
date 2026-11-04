import XCTest
@testable import PixelBudsBar

@MainActor
final class RaycastExtensionSyncTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }
    private var archive: URL { root.appendingPathComponent("Sources/PixelBudsBar/Resources/PixelBudsBar.rayext") }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("RaycastSync-" + UUID().uuidString)
    }

    private func commandNames(_ directory: URL) throws -> Set<String> {
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("package.json"))) as! [String: Any]
        return Set((manifest["commands"] as! [[String: Any]]).map { $0["name"] as! String })
    }

    func testSelectedPairedModelDeterminesSupportIncludingUnknownAndNoSelection() {
        let devices = [PairedBuds(id: "A", name: "A", model: .gen2, connected: false),
                       PairedBuds(id: "B", name: "B", model: .gen1, connected: true),
                       PairedBuds(id: "C", name: "C", model: .unknown, connected: true)]
        XCTAssertTrue(RaycastExtensionSync.supportsAdaptive(selectedID: "A", devices: devices))
        for id in ["B", "C", "missing", nil] {
            XCTAssertFalse(RaycastExtensionSync.supportsAdaptive(selectedID: id, devices: devices))
        }
    }

    func testManifestFilteringPreservesOtherCommandsAndIdentity() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("Raycast/package.json"))
        for support in [true, false] {
            let manifest = try JSONSerialization.jsonObject(with: RaycastInstaller.filteredManifest(data, supportsAdaptive: support)) as! [String: Any]
            XCTAssertEqual(manifest["name"] as? String, "pixel-buds-bar")
            XCTAssertEqual(manifest["author"] as? String, "kashamalaga")
            let names = Set((manifest["commands"] as! [[String: Any]]).map { $0["name"] as! String })
            XCTAssertEqual(names.contains("adaptive"), support)
            XCTAssertEqual(names.subtracting(["adaptive"]), Set(RaycastCommand.allCases.map(\.rawValue)).subtracting(["adaptive"]))
        }
    }

    func testNoImportOrDirectoryBeforeOptIn() async {
        let directory = temporaryDirectory()
        let sync = RaycastExtensionSync(directory: directory, debounce: .zero, archive: { XCTFail("Must not read archive"); return self.archive },
                                        importExtension: { _, _ in XCTFail("Must not import") })
        sync.update(supportsAdaptive: true)
        await sync.waitUntilIdle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testExplicitInstallFiltersImmediatelyAndReinstallForcesImport() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var activations: [Bool] = []
        let sync = RaycastExtensionSync(directory: directory, debounce: .zero, archive: { self.archive }, importExtension: { _, activate in
            XCTAssertFalse(try self.commandNames(directory).contains("adaptive"))
            activations.append(activate)
        })
        try await sync.install(supportsAdaptive: false)
        try await sync.install(supportsAdaptive: false)
        XCTAssertEqual(activations, [true, true])
    }

    func testMigrationStartupReconnectAndArchiveUpgrade() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try RaycastInstaller.prepare(archive: archive, directory: directory)
        var imports = 0
        func coordinator(_ archive: URL) -> RaycastExtensionSync {
            RaycastExtensionSync(directory: directory, debounce: .zero, archive: { archive }, importExtension: { _, activate in
                imports += 1
                XCTAssertFalse(activate)
            })
        }
        let migrated = coordinator(archive)
        migrated.update(supportsAdaptive: true)
        await migrated.waitUntilIdle()
        XCTAssertEqual(imports, 1)
        migrated.update(supportsAdaptive: true)
        await migrated.waitUntilIdle()
        let restarted = coordinator(archive)
        restarted.update(supportsAdaptive: true)
        await restarted.waitUntilIdle()
        XCTAssertEqual(imports, 1)
        let upgradedArchive = directory.appendingPathComponent("upgrade.rayext")
        var upgraded = try Data(contentsOf: archive)
        // ZIP readers accept a trailing archive comment; the revision must notice it.
        upgraded.append(Data([0]))
        try upgraded.write(to: upgradedArchive)
        let upgradedSync = coordinator(upgradedArchive)
        upgradedSync.update(supportsAdaptive: true)
        await upgradedSync.waitUntilIdle()
        XCTAssertNil(upgradedSync.lastError)
        XCTAssertEqual(imports, 2)
    }

    func testDebounceCoalescesRapidABA() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try RaycastInstaller.prepare(archive: archive, directory: directory)
        var imports: [Bool] = []
        let sync = RaycastExtensionSync(directory: directory, debounce: .milliseconds(10), archive: { self.archive }, importExtension: { _, _ in
            imports.append(try self.commandNames(directory).contains("adaptive"))
        })
        sync.update(supportsAdaptive: true)
        sync.update(supportsAdaptive: false)
        sync.update(supportsAdaptive: true)
        await sync.waitUntilIdle()
        XCTAssertEqual(imports, [true])
    }

    func testInFlightImportConvergesToLatestSelectionWithoutOverlap() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try RaycastInstaller.prepare(archive: archive, directory: directory)
        var imports: [Bool] = []
        var started: CheckedContinuation<Void, Never>?
        var release: CheckedContinuation<Void, Never>?
        let sync = RaycastExtensionSync(directory: directory, debounce: .zero, archive: { self.archive }, importExtension: { _, _ in
            imports.append(try self.commandNames(directory).contains("adaptive"))
            if imports.count == 1 {
                await withCheckedContinuation { continuation in
                    release = continuation
                    started?.resume()
                }
            }
        })
        await withCheckedContinuation { continuation in
            started = continuation
            sync.update(supportsAdaptive: true)
        }
        sync.update(supportsAdaptive: false)
        release?.resume()
        await sync.waitUntilIdle()
        XCTAssertEqual(imports, [true, false])
        sync.update(supportsAdaptive: true)
        await sync.waitUntilIdle()
        XCTAssertEqual(imports, [true, false, true])
    }

    func testFailedCapabilityChangeInvalidatesPreviousSuccessfulState() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var fail = false
        var imports: [Bool] = []
        let sync = RaycastExtensionSync(directory: directory, debounce: .zero, archive: { self.archive }, importExtension: { _, _ in
            imports.append(try self.commandNames(directory).contains("adaptive"))
            if fail { throw RaycastCommandError(message: "Fixture import failure") }
        })
        try await sync.install(supportsAdaptive: false)
        fail = true
        sync.update(supportsAdaptive: true)
        await sync.waitUntilIdle()
        XCTAssertNotNil(sync.lastError)
        fail = false
        sync.update(supportsAdaptive: false)
        await sync.waitUntilIdle()
        XCTAssertNil(sync.lastError)
        XCTAssertEqual(imports, [false, true, false])
        XCTAssertFalse(try commandNames(directory).contains("adaptive"))
    }

    func testFailedImportDoesNotPersistSuccessAndExplicitRetryWorks() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var fail = true
        let sync = RaycastExtensionSync(directory: directory, debounce: .zero, archive: { self.archive }, importExtension: { _, _ in
            if fail { throw RaycastCommandError(message: "Fixture import failure") }
        })
        do { try await sync.install(supportsAdaptive: false); XCTFail("Expected import error") } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("pixelbuds-install-state.json").path))
        fail = false
        try await sync.install(supportsAdaptive: false)
        XCTAssertNil(sync.lastError)
    }
}
