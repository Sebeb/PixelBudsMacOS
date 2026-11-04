import AppKit
import Combine
import HeadphoneCore
import ExtensionRuntime

struct AvailableProvider: Identifiable {
    let manifest: ExtensionManifest
    let bundleURL: URL?
    var id: String { manifest.id }
}

struct ProviderLibraryRow: Identifiable {
    let manifest: ExtensionManifest
    let record: ExtensionRecord?
    let installedBundle: ValidatedBundle?
    let available: AvailableProvider?
    var id: String { manifest.id }
    var isInstalled: Bool { record?.removed == false && record?.activeVersion != nil }
    var isEnabled: Bool { isInstalled && record?.enabled == true }
    var updateAvailable: Bool {
        guard let active = record?.activeVersion, let available else { return false }
        return available.manifest.version > active
    }
    var status: String {
        if isInstalled { return isEnabled ? "Installed" : "Disabled" }
        return "Available"
    }
}

struct DeviceCatalogRow: Identifiable {
    let profile: ModelProfile
    let providerID: String
    let providerName: String
    let version: ExtensionVersion
    let bundleURL: URL?
    let installed: Bool
    let enabled: Bool
    var id: String { "\(providerID)/\(version)/\(profile.id)" }
    var name: String { profile.name }
    var manufacturer: String { profile.manufacturer }
    var sourceLabel: String { installed ? (enabled ? "Installed" : "Disabled") : "Available" }
    var featureNames: String { profile.features.map(\.name).joined(separator: ", ") }

    func matches(_ query: String) -> Bool {
        let text = [name, manufacturer, profile.id, providerName, featureNames, profile.firmwareRange ?? "", profile.verification.displayName, version.description, sourceLabel].joined(separator: " ")
        return query.isEmpty || text.localizedStandardContains(query)
    }
}

extension Verification {
    var displayName: String {
        switch self {
        case .verified: return "Verified"
        case .experimental: return "Experimental"
        case .untested: return "Untested"
        case .unsupported: return "Unsupported"
        }
    }
}

/// UI operations are serialized; the application coordinates live session teardown.
@MainActor
final class ExtensionManagementModel: ObservableObject {
    @Published private(set) var rows: [ProviderLibraryRow] = []
    @Published private(set) var deviceRows: [DeviceCatalogRow] = []
    @Published private(set) var isBusy = false
    @Published private(set) var operationLabel: String?
    @Published private(set) var errorMessage: String?

    private let manager: ExtensionManager
    private let compatibility: HostCompatibility
    private var available: [AvailableProvider]
    private let healthCheck: ExtensionManager.HealthCheck?
    private let prepareChange: (String) async throws -> Void
    private let registryChanged: () async -> Void

    init(manager: ExtensionManager, compatibility: HostCompatibility,
         available: [AvailableProvider] = [], healthCheck: ExtensionManager.HealthCheck? = nil,
         prepareChange: @escaping (String) async throws -> Void = { _ in },
         registryChanged: @escaping () async -> Void = {}) {
        self.manager = manager
        self.compatibility = compatibility
        self.available = available
        self.healthCheck = healthCheck
        self.prepareChange = prepareChange
        self.registryChanged = registryChanged
    }

    func report(_ error: Error) { errorMessage = Self.message(for: error) }

    func clearError() { errorMessage = nil }

    func reload() async {
        do {
            let records = await manager.records()
            let bundles = try await manager.installedBundles()
            var names: [String: ExtensionManifest] = [:]
            var availableByID: [String: AvailableProvider] = [:]
            for candidate in available {
                if let previous = availableByID[candidate.id], previous.manifest.version >= candidate.manifest.version { continue }
                availableByID[candidate.id] = candidate
                names[candidate.id] = candidate.manifest
            }
            for bundle in bundles { names[bundle.manifest.id] = bundle.manifest }
            let recordsByID = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
            let bundlesByID = Dictionary(uniqueKeysWithValues: bundles.map { ($0.manifest.id, $0) })
            rows = names.values.map { manifest in
                ProviderLibraryRow(manifest: manifest, record: recordsByID[manifest.id],
                    installedBundle: bundlesByID[manifest.id], available: availableByID[manifest.id])
            }.sorted { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }

            var catalog: [String: DeviceCatalogRow] = [:]
            for candidate in available {
                for profile in candidate.manifest.models {
                    let row = DeviceCatalogRow(profile: profile, providerID: candidate.id,
                        providerName: candidate.manifest.name, version: candidate.manifest.version,
                        bundleURL: candidate.bundleURL, installed: false, enabled: false)
                    catalog[row.id] = row
                }
            }
            for bundle in bundles {
                for profile in bundle.manifest.models {
                    let row = DeviceCatalogRow(profile: profile, providerID: bundle.manifest.id,
                        providerName: bundle.manifest.name, version: bundle.manifest.version,
                        bundleURL: bundle.url, installed: true, enabled: recordsByID[bundle.manifest.id]?.enabled == true)
                    catalog[row.id] = row
                }
            }
            deviceRows = catalog.values.sorted {
                ($0.manufacturer, $0.name, $0.version.description) < ($1.manufacturer, $1.name, $1.version.description)
            }
        } catch { errorMessage = Self.message(for: error) }
    }

    func canInstall(_ candidate: AvailableProvider) -> Bool {
        candidate.bundleURL != nil && (try? compatibility.negotiate(candidate.manifest)) != nil
    }

    func installAvailable(_ candidate: AvailableProvider) async {
        guard let url = candidate.bundleURL else { return }
        await install(from: url, expectedManifest: candidate.manifest)
    }

    func install(from url: URL) async {
        await install(from: url, expectedManifest: nil)
    }

    private func install(from url: URL, expectedManifest: ExtensionManifest?) async {
        await mutate(label: "Installing…") {
            let inspected = try BundleValidator.validate(url, compatibility: self.compatibility)
            if let expectedManifest, inspected.manifest != expectedManifest {
                throw InstallationError.invalidBundle("Package does not match the selected extension version")
            }
            try await self.prepareChange(inspected.manifest.id)
            _ = try await self.manager.install(from: url, healthCheck: self.healthCheck)
            // Retain local metadata after uninstall so explicit reinstallation stays available.
            self.available.removeAll { $0.id == inspected.manifest.id && $0.manifest.version == inspected.manifest.version }
            self.available.append(AvailableProvider(manifest: inspected.manifest, bundleURL: url))
        }
    }

    func setEnabled(_ enabled: Bool, id: String) async {
        await mutate(label: enabled ? "Enabling…" : "Disabling…") {
            try await self.prepareChange(id)
            try await self.manager.setEnabled(enabled, id: id)
        }
    }

    func uninstall(id: String) async {
        await mutate(label: "Uninstalling…") {
            try await self.prepareChange(id)
            try await self.manager.uninstall(id: id)
        }
    }

    func rollback(id: String) async {
        await mutate(label: "Restoring previous version…") {
            try await self.prepareChange(id)
            try await self.manager.rollback(id: id, healthCheck: self.healthCheck)
        }
    }

    private func mutate(label: String, operation: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        operationLabel = label
        errorMessage = nil
        defer { isBusy = false; operationLabel = nil }
        do { try await operation() }
        catch { errorMessage = Self.message(for: error) }
        // Refresh even after failure: the previous installation may need to resume.
        await registryChanged()
        await reload()
    }

    static func message(for error: Error) -> String {
        if let error = error as? InstallationError {
            switch error {
            case .invalidBundle(let reason): return "Invalid extension package: \(reason)."
            case .untrustedPublisher: return "This extension's publisher is not approved."
            case .signatureRejected: return "The extension could not be verified."
            case .developerPathDenied: return "Choose an extension from the configured development folder."
            case .alreadyInstalled: return "This extension version is already installed."
            case .downgradeDenied: return "Use Restore Previous Version to roll back this extension."
            case .notInstalled: return "The extension is no longer installed."
            case .disabled: return "The extension is disabled."
            case .transactionInProgress: return "Another extension change is in progress."
            case .catalogUnavailable: return "The extension catalog is unavailable."
            }
        }
        if error is CompatibilityError { return "This extension requires a compatible app or macOS version." }
        return error.localizedDescription
    }
}
