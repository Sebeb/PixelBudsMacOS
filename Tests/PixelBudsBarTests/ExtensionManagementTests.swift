import AppKit
import SwiftUI
import XCTest
import HeadphoneCore
import ExtensionRuntime
@testable import PixelBudsBar

@MainActor
final class ExtensionManagementTests: XCTestCase {
    private let compatibility = HostCompatibility(version: .init(1, 0, 0), osVersion: .init(14, 0, 0), architecture: "arm64")
    private func root() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    private func manifest(_ version: Int = 1) -> ExtensionManifest {
        ExtensionManifest(id: "org.example.ui", publisherID: "fixture", name: "Fixture Provider", version: .init(version, 0, 0), executable: "Fixture", models: [
            ModelProfile(id: "headset", manufacturer: "Fixture", name: "Studio Headset", firmwareRange: "2.x", verification: .experimental,
                components: [.init(id: "headset", role: .headset, name: "Headset")],
                features: [.init(id: "org.example.ui.unknown", name: "Unknown future feature", verification: .untested, access: .readOnly, editor: .text)]),
            ModelProfile(id: "buds", manufacturer: "Fixture", name: "Stereo Buds", firmwareRange: "1.x", verification: .untested,
                components: [.init(id: "left", role: .left, name: "Left"), .init(id: "right", role: .right, name: "Right"), .init(id: "case", role: .caseUnit, name: "Case")],
                features: [.init(id: CommonFeature.noiseControl, name: "Noise Control", verification: .experimental, access: .readWrite, editor: .choice)])])
    }
    private func package(_ root: URL, version: Int = 1) throws -> URL {
        let url = root.appendingPathComponent("Fixture\(version).app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        let manifest = manifest(version)
        try JSONEncoder().encode(manifest).write(to: url.appendingPathComponent(BundleValidator.manifestPath))
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": manifest.id, "CFBundleExecutable": "Fixture", "CFBundlePackageType": "APPL"], format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
        let executable = url.appendingPathComponent("Contents/MacOS/Fixture")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        return url
    }
    private func manager(_ root: URL) throws -> ExtensionManager {
        try ExtensionManager(root: root.appendingPathComponent("store"), compatibility: compatibility, trust: DeveloperFixtureTrust(allowedRoots: [root]))
    }

    func testTransactionsCallbacksVersionsAndRetainedHistory() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let manager = try manager(root)
        let first = try package(root), second = try package(root, version: 2)
        var events: [String] = []
        let model = ExtensionManagementModel(manager: manager, compatibility: compatibility,
            available: [.init(manifest: manifest(2), bundleURL: second)], healthCheck: { _ in },
            prepareChange: { events.append("prepare:\($0)") }, registryChanged: { events.append("changed") })
        await model.install(from: first)
        XCTAssertEqual(events, ["prepare:org.example.ui", "changed"])
        XCTAssertTrue(model.rows[0].isEnabled)
        XCTAssertTrue(model.rows[0].updateAvailable)
        XCTAssertEqual(model.deviceRows.count, 4)
        await model.setEnabled(false, id: "org.example.ui")
        XCTAssertEqual(model.deviceRows.filter { $0.sourceLabel == "Disabled" }.count, 2)
        await model.install(from: second)
        XCTAssertFalse(model.rows[0].isEnabled)
        XCTAssertEqual(model.rows[0].record?.previousVersion, .init(1, 0, 0))
        let history = root.appendingPathComponent("store/DeviceHistory/history")
        try Data("preserve".utf8).write(to: history)
        await model.uninstall(id: "org.example.ui")
        XCTAssertFalse(model.rows[0].isInstalled)
        XCTAssertEqual(try String(contentsOf: history), "preserve")
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.isBusy)
    }

    func testFailurePreservesRegistryAndRestartsCoordinator() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let manager = try manager(root)
        try await manager.install(from: package(root)) { _ in }
        try await manager.install(from: package(root, version: 2)) { _ in }
        var changes = 0
        let model = ExtensionManagementModel(manager: manager, compatibility: compatibility, healthCheck: { _ in throw FixtureError.failed }, registryChanged: { changes += 1 })
        await model.rollback(id: "org.example.ui")
        XCTAssertEqual(model.rows[0].manifest?.version, .init(2, 0, 0))
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(changes, 1)
        let before = await manager.records()
        let cancelled = ExtensionManagementModel(manager: manager, compatibility: compatibility, prepareChange: { _ in throw CancellationError() })
        await cancelled.uninstall(id: "org.example.ui")
        let after = await manager.records()
        XCTAssertEqual(before, after)
    }

    func testAvailablePackageMustMatchDisplayedManifest() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let manager = try manager(root)
        let candidate = AvailableProvider(manifest: manifest(2), bundleURL: try package(root))
        let model = ExtensionManagementModel(manager: manager, compatibility: compatibility, available: [candidate], healthCheck: { _ in })
        await model.installAvailable(candidate)
        XCTAssertNotNil(model.errorMessage)
        let records = await manager.records()
        XCTAssertTrue(records.isEmpty)
    }

    func testConcurrentMutationIsIgnored() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let manager = try manager(root)
        let url = try package(root)
        var prepares = 0
        let model = ExtensionManagementModel(manager: manager, compatibility: compatibility,
            healthCheck: { _ in }, prepareChange: { _ in
                prepares += 1
                try await Task.sleep(for: .milliseconds(60))
            })
        let install = Task { await model.install(from: url) }
        await Task.yield()
        XCTAssertTrue(model.isBusy)
        await model.uninstall(id: "org.example.ui")
        await install.value
        XCTAssertEqual(prepares, 1)
        XCTAssertTrue(model.rows[0].isInstalled)
    }

    func testCatalogIdentitySearchAndMissingArtwork() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let model = ExtensionManagementModel(manager: try manager(root), compatibility: compatibility,
            available: [.init(manifest: manifest(), bundleURL: nil), .init(manifest: manifest(2), bundleURL: nil)])
        await model.reload()
        XCTAssertEqual(Set(model.deviceRows.map(\.id)).count, 4)
        XCTAssertEqual(model.deviceRows.filter { $0.matches("future feature") }.count, 2)
        XCTAssertEqual(model.deviceRows.filter { $0.matches("2.x") }.count, 2)
        XCTAssertEqual(model.deviceRows.filter { $0.matches("experimental") }.count, 2)
        XCTAssertFalse(model.canInstall(model.rows[0].available!))
        XCTAssertNil(ProviderArtworkView.image(reference: .init(path: "missing.png", accessibilityLabel: "Missing"), bundle: nil))
        XCTAssertNil(ProviderArtworkView.image(reference: .init(path: "../escape", accessibilityLabel: "Escape"), bundle: nil))
    }

    func testBrokenProviderRemainsVisibleAndUninstallable() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let manager = try manager(root)
        try await manager.install(from: package(root), healthCheck: { _ in })
        let bundle = try await manager.activeBundle(id: manifest().id)
        try FileManager.default.removeItem(at: bundle.url)
        let model = ExtensionManagementModel(manager: manager, compatibility: compatibility)
        await model.reload()
        XCTAssertEqual(model.rows.count, 1)
        XCTAssertEqual(model.rows[0].name, "Fixture Provider")
        XCTAssertEqual(model.rows[0].status, "Needs repair")
        XCTAssertTrue(model.rows[0].isInstalled)
        await model.uninstall(id: manifest().id)
        XCTAssertEqual(model.rows[0].status, "Removed")
        XCTAssertNil(model.errorMessage)
    }
    func testRejectedImportDoesNotPrepareAndAvailableArtRequiresExactMetadata() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let manager = try manager(root), url = try package(root)
        try await manager.install(from: url, healthCheck: { _ in })
        var prepares = 0, changes = 0
        let model = ExtensionManagementModel(manager: manager, compatibility: compatibility,
            available: [.init(manifest: manifest(2), bundleURL: url)], healthCheck: { _ in }, prepareChange: { _ in prepares += 1 }, registryChanged: { changes += 1 })
        await model.install(from: url)
        XCTAssertEqual(prepares, 0)
        XCTAssertEqual(changes, 0)
        XCTAssertNotNil(model.errorMessage)
        await model.reload()
        XCTAssertTrue(model.deviceRows.filter { $0.version == .init(2, 0, 0) }.allSatisfy { $0.bundle == nil })
        XCTAssertTrue(model.deviceRows.filter { $0.installed }.allSatisfy { $0.bundle != nil })
    }
    func testCatalogSortsVersionsNumericallyAndRestoreNamesTarget() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let manager = try manager(root)
        try await manager.install(from: package(root), healthCheck: { _ in })
        try await manager.install(from: package(root, version: 2), healthCheck: { _ in })
        try await manager.rollback(id: manifest().id, healthCheck: { _ in })
        let model = ExtensionManagementModel(manager: manager, compatibility: compatibility,
            available: [.init(manifest: manifest(10), bundleURL: nil), .init(manifest: manifest(2), bundleURL: nil)])
        await model.reload()
        XCTAssertEqual(model.rows[0].restoreLabel, "Restore Version 2.0.0")
        XCTAssertEqual(model.deviceRows.filter { $0.profile.id == "headset" }.map(\.version), [.init(1, 0, 0), .init(2, 0, 0), .init(10, 0, 0)])
    }

    func testArtworkRequiresValidatedMetadataAndContainedResourceDirectory() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let manager = try manager(root), url = try package(root)
        let reference = ArtworkReference(path: "pixel.png", accessibilityLabel: "Fixture")
        let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=")!
        try pixel.write(to: url.appendingPathComponent("Contents/Resources/pixel.png"))
        var declared = manifest(); declared.models[0].popupArtwork = reference
        try JSONEncoder().encode(declared).write(to: url.appendingPathComponent(BundleValidator.manifestPath))
        let model = ExtensionManagementModel(manager: manager, compatibility: compatibility,
            available: [.init(manifest: declared, bundleURL: url)])
        await model.reload()
        let validated = try XCTUnwrap(model.deviceRows.first?.bundle)
        XCTAssertNotNil(ProviderArtworkView.image(reference: reference, bundle: validated))
        let outside = root.appendingPathComponent("outsideResources")
        try FileManager.default.moveItem(at: url.appendingPathComponent("Contents/Resources"), to: outside)
        try FileManager.default.createSymbolicLink(at: url.appendingPathComponent("Contents/Resources"), withDestinationURL: outside)
        XCTAssertNil(ProviderArtworkView.image(reference: reference, bundle: validated))
    }

    func testNativeCatalogAndManagementEvidence() async throws {
        guard let directory = ProcessInfo.processInfo.environment["PROVIDER_UI_EVIDENCE"] else {
            throw XCTSkip("Set PROVIDER_UI_EVIDENCE for hardware-free native fixture windows")
        }
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/GoogleProvider/Resources")
        var candidates: [AvailableProvider] = []
        for version in 1...5 {
            let package = try package(root, version: version)
            for file in ["PixelBudGen1Left.svg", "PixelBudGen1Right.svg", "PixelBudsPro-Left.png", "PixelBudsPro-Right.png"] {
                try FileManager.default.copyItem(at: source.appendingPathComponent(file), to: package.appendingPathComponent("Contents/Resources/" + file))
            }
            var manifest = manifest(version)
            manifest.models[1].name = "Pixel artwork fixture"
            manifest.models[1].components[0].menuBarArtwork = .init(path: "PixelBudGen1Left.svg", isTemplate: true, accessibilityLabel: "Left status icon")
            manifest.models[1].components[0].popupArtwork = .init(path: "PixelBudsPro-Left.png", accessibilityLabel: "Left popup photo")
            manifest.models[1].components[1].menuBarArtwork = .init(path: "PixelBudGen1Right.svg", isTemplate: true, accessibilityLabel: "Right status icon")
            manifest.models[1].components[1].popupArtwork = .init(path: "PixelBudsPro-Right.png", accessibilityLabel: "Right popup photo fixture")
            let names = ["Noise Control", "Equalizer", "Balance", "Mono Audio", "Conversation Detection", "Wearing Detection", "Multipoint", "Gestures", "Find Device", "Touch Controls", "Volume EQ", "Hearing Notifications", "Noise Cycle"]
            manifest.models[1].features = names.enumerated().map { index, name in
                .init(id: "org.example.ui.feature\(index)", name: name, verification: index == 2 ? .experimental : .untested, access: .readWrite, editor: .toggle)
            }
            try JSONEncoder().encode(manifest).write(to: package.appendingPathComponent(BundleValidator.manifestPath))
            candidates.append(.init(manifest: manifest, bundleURL: package))
        }
        let model = ExtensionManagementModel(manager: try manager(root), compatibility: compatibility, available: candidates)
        await model.reload()
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        for dark in [false, true] {
            let catalogController = DeveloperDeviceCatalogWindowController(model: model)
            let catalog = try XCTUnwrap(catalogController.window?.contentView)
            let providers = NSHostingView(rootView: ProviderExtensionsView(model: model))
            for (name, host, size) in [("catalog", catalog as NSView, NSSize(width: 1540, height: 650)), ("providers", providers as NSView, NSSize(width: 700, height: 400))] {
                let window = name == "catalog" ? try XCTUnwrap(catalogController.window)
                    : NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.title = "Hardware-free \(name) fixture"
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                if name != "catalog" { window.contentView = host }
                window.center(); window.orderFrontRegardless()
                try await Task.sleep(for: .milliseconds(700))
                host.layoutSubtreeIfNeeded()
                if name == "catalog" {
                    XCTAssertEqual(window.contentView?.bounds.width, 1320)
                    XCTAssertEqual(window.contentView?.bounds.height, 680)
                }
                let capture = Process()
                capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png").path]
                try capture.run(); capture.waitUntilExit()
                XCTAssertEqual(capture.terminationStatus, 0)
                window.close()
            }
        }
    }
}
private enum FixtureError: Error { case failed }
