import XCTest
@testable import PixelBudsBar

/// Opt-in importer-only fixture. Never creates a view model or sends device commands.
@MainActor
final class RaycastNativeImportFixtureTests: XCTestCase {
    func testRapidSelectedModelImports() async throws {
        guard let path = ProcessInfo.processInfo.environment["PIXELBUDS_NATIVE_IMPORT_FIXTURE"] else {
            throw XCTSkip("Requires an explicit native importer verification directory")
        }
        let directory = URL(fileURLWithPath: path)
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let archive = source.appendingPathComponent("Sources/PixelBudsBar/Resources/PixelBudsBar.rayext")
        _ = try RaycastInstaller.prepare(archive: archive, directory: directory)
        let sync = RaycastExtensionSync(directory: directory, debounce: .zero, archive: { archive })
        let devices = [PairedBuds(id: "pro2", name: "Fixture Pro 2", model: .gen2, connected: false),
                       PairedBuds(id: "pro", name: "Fixture Pro", model: .gen1, connected: false)]
        for selectedID in ["pro2", "pro", "pro2", "pro"] {
            sync.update(supportsAdaptive: RaycastExtensionSync.supportsAdaptive(selectedID: selectedID, devices: devices))
            try await Task.sleep(for: .milliseconds(30))
        }
        await sync.waitUntilIdle()
        XCTAssertNil(sync.lastError)
    }

    func testSelectedModelImports() async throws {
        guard let path = ProcessInfo.processInfo.environment["PIXELBUDS_NATIVE_IMPORT_FIXTURE"] else {
            throw XCTSkip("Requires an explicit native importer verification directory")
        }
        let directory = URL(fileURLWithPath: path)
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let archive = source.appendingPathComponent("Sources/PixelBudsBar/Resources/PixelBudsBar.rayext")
        _ = try RaycastInstaller.prepare(archive: archive, directory: directory)
        let sync = RaycastExtensionSync(directory: directory, debounce: .milliseconds(100), archive: { archive })
        let devices = [PairedBuds(id: "pro2", name: "Fixture Pro 2", model: .gen2, connected: false),
                       PairedBuds(id: "pro", name: "Fixture Pro", model: .gen1, connected: false)]
        for (index, selectedID) in ["pro2", "pro", "pro2"].enumerated() {
            sync.update(supportsAdaptive: RaycastExtensionSync.supportsAdaptive(selectedID: selectedID, devices: devices))
            await sync.waitUntilIdle()
            XCTAssertNil(sync.lastError)
            try Data(selectedID.utf8).write(to: directory.appendingPathComponent("stage-\(index)"))
            let deadline = Date().addingTimeInterval(60)
            while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("continue-\(index)").path) {
                guard Date() < deadline else { return XCTFail("Native inspection did not acknowledge stage \(index)") }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}
