import AppKit
import CryptoKit

struct RaycastExtensionState: Codable, Equatable {
    let revision: String
    let supportsAdaptive: Bool
}

/// Serializes native imports because Raycast indexes the directory asynchronously.
@MainActor
final class RaycastExtensionSync {
    static let shared = RaycastExtensionSync()
    static func supportsAdaptive(selectedID: String?, devices: [PairedBuds]) -> Bool {
        devices.first { $0.id == selectedID }?.model.supportsAdaptiveAnc ?? false
    }

    private let directory: URL
    private let archive: () throws -> URL
    private let importExtension: (URL, Bool) async throws -> Void
    private let debounce: Duration
    private var desiredSupport = false
    private var generation = 0
    private var force = false
    private var optedIn = false
    private var foregroundInstall = false
    private var worker: Task<Void, Never>?
    private(set) var lastError: Error?
    private var stateURL: URL { directory.appendingPathComponent("pixelbuds-install-state.json") }

    init(directory: URL? = nil,
         debounce: Duration = .milliseconds(600),
         archive: @escaping () throws -> URL = {
             guard let url = Bundle.main.url(forResource: "PixelBudsBar", withExtension: "rayext")
                ?? Bundle.module.url(forResource: "PixelBudsBar", withExtension: "rayext") else {
                 throw RaycastCommandError(message: "The Raycast extension is missing from this app.")
             }
             return url
         },
         importExtension: @escaping (URL, Bool) async throws -> Void = RaycastExtensionSync.openImport) {
        let directory = directory ?? RaycastBridge.directory.appendingPathComponent("Raycast", isDirectory: true)
        self.directory = directory
        self.debounce = debounce
        self.archive = archive
        self.importExtension = importExtension
        // The app-owned source directory is the opt-in record for older installs.
        optedIn = FileManager.default.fileExists(atPath: directory.appendingPathComponent("package.json").path)
    }

    func update(supportsAdaptive: Bool) {
        guard worker == nil || desiredSupport != supportsAdaptive else { return }
        desiredSupport = supportsAdaptive
        generation += 1
        start()
    }

    func install(supportsAdaptive: Bool) async throws {
        optedIn = true
        desiredSupport = supportsAdaptive
        generation += 1
        force = true
        foregroundInstall = true
        start()
        await waitUntilIdle()
        if let lastError { throw lastError }
    }

    func waitUntilIdle() async { await worker?.value }

    private func start() {
        guard optedIn, worker == nil else { return }
        worker = Task { await run() }
    }

    private func run() async {
        defer { worker = nil }
        while true {
            let token = generation
            if !foregroundInstall { try? await Task.sleep(for: debounce) }
            if token != generation { continue }
            let support = desiredSupport
            let forced = force
            let activate = foregroundInstall
            do {
                let archive = try archive()
                let revision = try SHA256.hash(data: Data(contentsOf: archive)).map { String(format: "%02x", $0) }.joined()
                let state = RaycastExtensionState(revision: revision, supportsAdaptive: support)
                let previous = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(RaycastExtensionState.self, from: $0) }
                if forced || previous != state {
                    // Extraction changes the managed manifest before Raycast imports it.
                    // An interrupted preparation must never retain a successful cache record.
                    if FileManager.default.fileExists(atPath: stateURL.path) {
                        try FileManager.default.removeItem(at: stateURL)
                    }
                    let directory = directory
                    let url = try await Task.detached {
                        try RaycastInstaller.prepare(archive: archive, directory: directory, supportsAdaptive: support)
                    }.value
                    // Selection may have changed during extraction. Import only the latest manifest.
                    if token != generation { continue }
                    try await importExtension(url, activate)
                    try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
                }
                if token == generation {
                    force = false
                    foregroundInstall = false
                }
                lastError = nil
            } catch {
                if token == generation {
                    force = false
                    foregroundInstall = false
                }
                lastError = error
                NSLog("Raycast extension sync failed: %@", error.localizedDescription)
            }
            if token == generation { return }
        }
    }

    private static func openImport(_ url: URL, activate: Bool) async throws {
        guard let raycast = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.raycast.macos") else {
            throw RaycastCommandError(message: "Raycast is not installed.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activate
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.open([url], withApplicationAt: raycast, configuration: configuration) { _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }
}
