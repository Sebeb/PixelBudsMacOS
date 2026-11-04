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
    let id: String
    let manifest: ExtensionManifest?
    let record: ExtensionRecord?
    let installedBundle: ValidatedBundle?
    let available: AvailableProvider?
    let issue: ExtensionInspectionIssue?
    var name: String { manifest?.name ?? id }
    var publisher: String { manifest?.publisherID ?? id }
    var versionLabel: String { (record?.activeVersion ?? manifest?.version)?.description ?? "" }
    var modelNames: String { manifest?.models.map(\.name).joined(separator: ", ") ?? "" }
    var restoreLabel: String { "Restore Version \(record?.previousVersion?.description ?? "")" }
    var isInstalled: Bool { record?.removed == false && record?.activeVersion != nil }
    var isEnabled: Bool { isInstalled && record?.enabled == true }
    var updateAvailable: Bool {
        guard let active = record?.activeVersion, let available else { return false }
        return available.manifest.version > active
    }
    var status: String {
        if issue == .incompatible { return "Requires app update" }
        if issue != nil { return "Needs repair" }
        if isInstalled { return isEnabled ? "Installed" : "Disabled" }
        return record?.removed == true ? "Removed" : "Available"
    }
}

struct DeviceCatalogRow: Identifiable {
    let profile: ModelProfile
    let providerID: String
    let providerName: String
    let version: ExtensionVersion
    let bundle: ValidatedBundle?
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
    private var reloadGeneration = 0
    private var changePrepared = false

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
        reloadGeneration += 1
        let generation = reloadGeneration
        let candidates = available
        let inspections = await manager.inspections()
        let bundles = inspections.compactMap(\.bundle)
        var availableByID: [String: AvailableProvider] = [:]
        var catalog: [String: DeviceCatalogRow] = [:]
        for candidate in candidates {
            if availableByID[candidate.id].map({ $0.manifest.version < candidate.manifest.version }) ?? true {
                availableByID[candidate.id] = candidate
            }
            let validated: ValidatedBundle?
            if let url = candidate.bundleURL {
                validated = try? await manager.validatePackage(from: url, expectedManifest: candidate.manifest)
            } else { validated = nil }
            for profile in candidate.manifest.models {
                let row = DeviceCatalogRow(profile: profile, providerID: candidate.id,
                    providerName: candidate.manifest.name, version: candidate.manifest.version,
                    bundle: validated, installed: false, enabled: false)
                catalog[row.id] = row
            }
        }
        let inspectionsByID = Dictionary(uniqueKeysWithValues: inspections.map { ($0.record.id, $0) })
        let ids = Set(inspectionsByID.keys).union(availableByID.keys)
        let newRows = ids.map { id in
            let inspection = inspectionsByID[id]
            let candidate = availableByID[id]
            return ProviderLibraryRow(id: id,
                manifest: inspection?.bundle?.manifest ?? inspection?.record.lastKnownManifest ?? candidate?.manifest,
                record: inspection?.record, installedBundle: inspection?.bundle, available: candidate, issue: inspection?.issue)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for bundle in bundles {
            for profile in bundle.manifest.models {
                let row = DeviceCatalogRow(profile: profile, providerID: bundle.manifest.id,
                    providerName: bundle.manifest.name, version: bundle.manifest.version,
                    bundle: bundle, installed: true, enabled: inspectionsByID[bundle.manifest.id]?.record.enabled == true)
                catalog[row.id] = row
            }
        }
        guard generation == reloadGeneration else { return }
        rows = newRows
        deviceRows = catalog.values.sorted {
            if ($0.manufacturer, $0.name) != ($1.manufacturer, $1.name) {
                return ($0.manufacturer, $0.name) < ($1.manufacturer, $1.name)
            }
            return $0.version < $1.version
        }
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
            let record = try await self.manager.install(from: url, expectedManifest: expectedManifest,
                prepareActivation: { manifest in try await self.prepare(manifest.id) }, healthCheck: self.healthCheck)
            if let manifest = record.lastKnownManifest {
                self.available.removeAll { $0.id == manifest.id && $0.manifest.version == manifest.version }
                self.available.append(AvailableProvider(manifest: manifest, bundleURL: url))
            }
        }
    }

    func setEnabled(_ enabled: Bool, id: String) async {
        await mutate(label: enabled ? "Enabling…" : "Disabling…") {
            try await self.prepare(id)
            try await self.manager.setEnabled(enabled, id: id)
        }
    }

    func uninstall(id: String) async {
        await mutate(label: "Uninstalling…") {
            try await self.prepare(id)
            try await self.manager.uninstall(id: id)
        }
    }

    func rollback(id: String) async {
        await mutate(label: "Restoring previous version…") {
            try await self.prepare(id)
            try await self.manager.rollback(id: id, healthCheck: self.healthCheck)
        }
    }

    private func prepare(_ id: String) async throws {
        changePrepared = true
        try await prepareChange(id)
    }

    private func mutate(label: String, operation: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        reloadGeneration += 1
        operationLabel = label
        errorMessage = nil
        changePrepared = false
        defer { isBusy = false; operationLabel = nil }
        var changed = false
        do { try await operation(); changed = true }
        catch { errorMessage = Self.message(for: error) }
        // Resume the previous session after a failure only if preparation touched it.
        if changed || changePrepared { await registryChanged() }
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
            case .downgradeDenied: return "Choose a package at least as recent as the highest installed version. If a retained version is available, use its Restore action."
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
