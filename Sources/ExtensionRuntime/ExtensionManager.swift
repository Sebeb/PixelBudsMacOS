import Foundation
import HeadphoneCore

public struct ExtensionRecord: Codable, Equatable, Sendable {
    public var id: String
    public var activeVersion: ExtensionVersion?
    public var previousVersion: ExtensionVersion?
    public var highestVersion: ExtensionVersion
    public var enabled: Bool
    public var removed: Bool
    /// Display metadata only. Execution always requires fresh bundle validation.
    public var lastKnownManifest: ExtensionManifest? = nil
}
extension ExtensionRecord {
    private enum CodingKeys: String, CodingKey { case id, activeVersion, previousVersion, highestVersion, enabled, removed, lastKnownManifest }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        activeVersion = try values.decodeIfPresent(ExtensionVersion.self, forKey: .activeVersion)
        previousVersion = try values.decodeIfPresent(ExtensionVersion.self, forKey: .previousVersion)
        highestVersion = try values.decode(ExtensionVersion.self, forKey: .highestVersion)
        enabled = try values.decode(Bool.self, forKey: .enabled)
        removed = try values.decode(Bool.self, forKey: .removed)
        // Future display vocabulary must not prevent repair of the installed record.
        lastKnownManifest = try? values.decodeIfPresent(ExtensionManifest.self, forKey: .lastKnownManifest)
    }
}

public enum ExtensionInspectionIssue: String, Sendable {
    case missing, incompatible, untrusted, invalid
}
public struct ExtensionInspection: Sendable {
    public let record: ExtensionRecord
    public let bundle: ValidatedBundle?
    public let issue: ExtensionInspectionIssue?
}

private struct Registry: Codable { var schemaVersion = 1; var records: [String: ExtensionRecord] = [:] }
private struct InstallJournal: Codable { let extensionID: String; let version: ExtensionVersion }
private struct UninstallJournal: Codable { let extensionID: String; let stagedName: String }

/// The application owns one manager per store. Disk registry replacement is the commit point.
public actor ExtensionManager {
    public typealias HealthCheck = @Sendable (ValidatedBundle) async throws -> Void
    public let root: URL
    private let compatibility: HostCompatibility
    private let trust: any BundleTrustVerifier
    private var registry: Registry
    private var mutating = false
    private var registryURL: URL { root.appendingPathComponent("ExtensionRegistry/registry.json") }
    public init(root: URL, compatibility: HostCompatibility, trust: any BundleTrustVerifier) throws {
        self.root = root.standardizedFileURL; self.compatibility = compatibility; self.trust = trust
        let fm = FileManager.default
        for path in ["Extensions", "ExtensionRegistry", "ExtensionData", "DeviceHistory", ".staging"] {
            let directory = root.appendingPathComponent(path)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().standardizedFileURL.path else {
                throw InstallationError.invalidBundle("Managed store may not contain symbolic links")
            }
        }
        let url = root.appendingPathComponent("ExtensionRegistry/registry.json")
        registry = fm.fileExists(atPath: url.path) ? try JSONDecoder().decode(Registry.self, from: Data(contentsOf: url)) : Registry()
        guard registry.schemaVersion == 1 else { throw InstallationError.invalidBundle("Unknown registry schema") }
        for (id, record) in registry.records {
            guard BundleValidator.safeID(id), record.id == id else { throw InstallationError.invalidBundle("Invalid registry identity") }
        }
        let uninstallJournalURL = root.appendingPathComponent("ExtensionRegistry/uninstall-journal.json")
        if fm.fileExists(atPath: uninstallJournalURL.path) {
            let journal = try JSONDecoder().decode(UninstallJournal.self, from: Data(contentsOf: uninstallJournalURL))
            guard BundleValidator.safeID(journal.extensionID), journal.stagedName.hasPrefix("uninstall-"),
                  UUID(uuidString: String(journal.stagedName.dropFirst("uninstall-".count))) != nil else {
                throw InstallationError.invalidBundle("Invalid uninstall journal")
            }
            let staged = try BundleValidator.contained(journal.stagedName, in: root.appendingPathComponent(".staging"))
            let original = try BundleValidator.contained(journal.extensionID, in: root.appendingPathComponent("Extensions"))
            if fm.fileExists(atPath: staged.path), registry.records[journal.extensionID]?.removed == false {
                guard !fm.fileExists(atPath: original.path) else {
                    throw InstallationError.invalidBundle("Uninstall recovery found conflicting provider directories")
                }
                try fm.moveItem(at: staged, to: original)
            }
            try fm.removeItem(at: uninstallJournalURL)
        }
        // Recover interrupted removal before discarding disposable staging data.
        for item in try fm.contentsOfDirectory(at: root.appendingPathComponent(".staging"), includingPropertiesForKeys: nil) {
            try? fm.removeItem(at: item)
        }
        let journalURL = root.appendingPathComponent("ExtensionRegistry/journal.json")
        if fm.fileExists(atPath: journalURL.path) {
            let journal = try JSONDecoder().decode(InstallJournal.self, from: Data(contentsOf: journalURL))
            guard BundleValidator.safeID(journal.extensionID) else { throw InstallationError.invalidBundle("Invalid journal identity") }
            if registry.records[journal.extensionID]?.activeVersion != journal.version {
                let abandoned = try BundleValidator.contained("\(journal.extensionID)/\(journal.version)", in: root.appendingPathComponent("Extensions"))
                if fm.fileExists(atPath: abandoned.path) { try fm.removeItem(at: abandoned) }
            }
            try fm.removeItem(at: journalURL)
        }
    }
    public func records() -> [ExtensionRecord] { registry.records.values.sorted { $0.id < $1.id } }
    public func activeBundle(id: String) throws -> ValidatedBundle {
        guard let record = registry.records[id], !record.removed, let version = record.activeVersion else { throw InstallationError.notInstalled }
        guard record.enabled else { throw InstallationError.disabled }
        return try verifiedBundle(id: id, version: version)
    }
    public func inspections() -> [ExtensionInspection] {
        records().map { record in
            guard !record.removed, let version = record.activeVersion else {
                return ExtensionInspection(record: record, bundle: nil, issue: nil)
            }
            do {
                return ExtensionInspection(record: record, bundle: try verifiedBundle(id: record.id, version: version), issue: nil)
            } catch {
                let issue: ExtensionInspectionIssue
                if error is CompatibilityError { issue = .incompatible }
                else if let failure = error as? InstallationError,
                        [.signatureRejected, .untrustedPublisher, .developerPathDenied].contains(failure) { issue = .untrusted }
                else if let path = try? bundleURL(id: record.id, version: version),
                        !FileManager.default.fileExists(atPath: path.path) { issue = .missing }
                else { issue = .invalid }
                return ExtensionInspection(record: record, bundle: nil, issue: issue)
            }
        }
    }
    public func installedBundles() throws -> [ValidatedBundle] {
        inspections().compactMap(\.bundle)
    }
    public func installedProfiles() throws -> [ModelProfile] {
        try installedBundles().flatMap { $0.manifest.models }
    }
    public func validatePackage(from source: URL, expectedManifest: ExtensionManifest? = nil) throws -> ValidatedBundle {
        let bundle = try BundleValidator.validate(source, compatibility: compatibility)
        try trust.verify(bundle)
        if let expectedManifest, bundle.manifest != expectedManifest {
            throw InstallationError.invalidBundle("Package does not match selected metadata")
        }
        return bundle
    }
    /// Explicit local package install/update. No remote download or unsigned feed is implied.
    @discardableResult
    public func install(from source: URL, healthCheck: HealthCheck? = nil) async throws -> ExtensionRecord {
        try await performInstall(from: source, expected: nil, healthCheck: healthCheck)
    }
    @discardableResult
    public func install(from source: URL, expectedManifest: ExtensionManifest?,
                        prepareActivation: (@Sendable (ExtensionManifest) async throws -> Void)? = nil,
                        healthCheck: HealthCheck? = nil) async throws -> ExtensionRecord {
        try await performInstall(from: source, expected: nil, expectedManifest: expectedManifest, prepareActivation: prepareActivation, healthCheck: healthCheck)
    }
    private func performInstall(from source: URL, expected: CatalogRelease?, expectedManifest: ExtensionManifest? = nil,
                                prepareActivation: (@Sendable (ExtensionManifest) async throws -> Void)? = nil, healthCheck: HealthCheck?) async throws -> ExtensionRecord {
        guard !mutating else { throw InstallationError.transactionInProgress }
        mutating = true; defer { mutating = false }
        let original = try BundleValidator.validate(source, compatibility: compatibility)
        try trust.verify(original)
        let manifest = original.manifest
        if let expectedManifest, manifest != expectedManifest { throw InstallationError.invalidBundle("Package does not match selected metadata") }
        if let previous = registry.records[manifest.id], manifest.version < previous.highestVersion { throw InstallationError.downgradeDenied }
        let destination = try bundleURL(id: manifest.id, version: manifest.version)
        let old = registry.records[manifest.id]
        let retained = old?.removed == false
            && (old?.activeVersion == manifest.version || old?.previousVersion == manifest.version)
        if retained {
            _ = try verifiedBundle(id: manifest.id, version: manifest.version)
            if old?.activeVersion == manifest.version { throw InstallationError.alreadyInstalled }
        }
        let stage = root.appendingPathComponent(".staging/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stage) }
        let stagedURL = stage.appendingPathComponent("ManufacturerSupport.app")
        try FileManager.default.copyItem(at: source, to: stagedURL)
        let staged = try BundleValidator.validate(stagedURL, compatibility: compatibility)
        guard staged.manifest == original.manifest else { throw InstallationError.invalidBundle("Package changed during copy") }
        try trust.verify(staged)
        if let expected {
            guard staged.manifest == expected.manifest, try BundleDigest.sha256(stagedURL) == expected.bundleSHA256.lowercased() else {
                throw InstallationError.signatureRejected
            }
        }
        let digest = try BundleDigest.sha256(stagedURL)
        if retained, try BundleDigest.sha256(destination) != digest {
            throw InstallationError.invalidBundle("Retained version differs from selected package")
        }
        try await prepareActivation?(manifest)
        // Bind activation to the already inspected copy, including after a suspending callback.
        let prepared = try BundleValidator.validate(stagedURL, compatibility: compatibility)
        try trust.verify(prepared)
        guard prepared.manifest == manifest, try BundleDigest.sha256(stagedURL) == digest else {
            throw InstallationError.invalidBundle("Staged package changed before activation")
        }
        let journal = root.appendingPathComponent("ExtensionRegistry/journal.json")
        let versionDirectory = destination.deletingLastPathComponent()
        if !retained {
            // Only unreferenced leftovers are disposable. Retained rollback versions are never replaced.
            if FileManager.default.fileExists(atPath: versionDirectory.path) { try FileManager.default.removeItem(at: versionDirectory) }
            try JSONEncoder().encode(InstallJournal(extensionID: manifest.id, version: manifest.version)).write(to: journal, options: .atomic)
            try FileManager.default.createDirectory(at: versionDirectory, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: stagedURL, to: destination)
        }
        do {
            let installed = try verifiedBundle(id: manifest.id, version: manifest.version)
            guard installed.manifest == manifest, try BundleDigest.sha256(destination) == digest else {
                throw InstallationError.invalidBundle("Installed package changed before activation")
            }
            if let healthCheck { try await healthCheck(installed) }
            else {
                let process = try await ExtensionProcess.launch(executable: installed.executableURL, manifest: manifest, compatibility: compatibility)
                await process.stop()
            }
            let record = ExtensionRecord(id: manifest.id, activeVersion: manifest.version, previousVersion: old?.activeVersion,
                highestVersion: max(old?.highestVersion ?? manifest.version, manifest.version),
                enabled: old?.removed == false ? old!.enabled : true, removed: false, lastKnownManifest: manifest)
            var next = registry; next.records[manifest.id] = record
            try persist(next)
            try? FileManager.default.removeItem(at: journal)
            return record
        } catch {
            if !retained { try? FileManager.default.removeItem(at: versionDirectory) }
            try? FileManager.default.removeItem(at: journal)
            throw error
        }
    }
    @discardableResult
    public func update(from package: URL, release: VerifiedRelease, healthCheck: HealthCheck? = nil) async throws -> ExtensionRecord {
        guard release.expiresAt > Date() else { throw InstallationError.catalogUnavailable }
        let expected = release.release
        let bundle = try BundleValidator.validate(package, compatibility: compatibility)
        guard bundle.manifest == expected.manifest, try BundleDigest.sha256(package) == expected.bundleSHA256.lowercased() else {
            throw InstallationError.signatureRejected
        }
        return try await performInstall(from: package, expected: expected, healthCheck: healthCheck)
    }
    public func setEnabled(_ enabled: Bool, id: String) throws {
        guard !mutating else { throw InstallationError.transactionInProgress }
        guard var record = registry.records[id], !record.removed else { throw InstallationError.notInstalled }
        if enabled, let version = record.activeVersion { _ = try verifiedBundle(id: id, version: version) }
        record.enabled = enabled
        var next = registry; next.records[id] = record; try persist(next)
    }
    public func uninstall(id: String) throws {
        guard !mutating else { throw InstallationError.transactionInProgress }
        guard var record = registry.records[id] else { throw InstallationError.notInstalled }
        let fm = FileManager.default
        let directory = try BundleValidator.contained(id, in: root.appendingPathComponent("Extensions"))
        let stagedName = "uninstall-" + UUID().uuidString
        let staged = root.appendingPathComponent(".staging/" + stagedName)
        let journal = root.appendingPathComponent("ExtensionRegistry/uninstall-journal.json")
        let hadDirectory = fm.fileExists(atPath: directory.path)
        if hadDirectory {
            try JSONEncoder().encode(UninstallJournal(extensionID: id, stagedName: stagedName)).write(to: journal, options: .atomic)
            do { try fm.moveItem(at: directory, to: staged) }
            catch { try? fm.removeItem(at: journal); throw error }
        }
        record.enabled = false; record.removed = true; record.activeVersion = nil; record.previousVersion = nil
        var next = registry; next.records[id] = record
        do { try persist(next) }
        catch {
            // Keep the journal if restoration fails so startup can recover the old activation.
            if hadDirectory { try fm.moveItem(at: staged, to: directory) }
            try? fm.removeItem(at: journal)
            throw error
        }
        // After the registry commit, staged executables can never be activated.
        // Locked trash is disposable and retried during the next startup cleanup.
        if hadDirectory { try? fm.removeItem(at: staged) }
        try? fm.removeItem(at: journal)
    }
    public func rollback(id: String, healthCheck: HealthCheck? = nil) async throws {
        guard !mutating else { throw InstallationError.transactionInProgress }
        guard var record = registry.records[id], !record.removed, let previous = record.previousVersion else { throw InstallationError.notInstalled }
        mutating = true; defer { mutating = false }
        let bundle = try verifiedBundle(id: id, version: previous)
        if let healthCheck { try await healthCheck(bundle) }
        else {
            let process = try await ExtensionProcess.launch(executable: bundle.executableURL, manifest: bundle.manifest, compatibility: compatibility)
            await process.stop()
        }
        record.previousVersion = record.activeVersion; record.activeVersion = previous
        record.lastKnownManifest = bundle.manifest
        var next = registry; next.records[id] = record; try persist(next)
    }
    /// Seed updates respect a user's persisted disable/remove decisions and newer installed versions.
    public func shouldInstallSeed(_ manifest: ExtensionManifest) -> Bool {
        guard let record = registry.records[manifest.id] else { return true }
        return !record.removed && record.enabled && manifest.version > record.highestVersion
    }
    private func persist(_ next: Registry) throws {
        try JSONEncoder().encode(next).write(to: registryURL, options: .atomic)
        registry = next
    }
    private func bundleURL(id: String, version: ExtensionVersion) throws -> URL {
        guard BundleValidator.safeID(id) else { throw InstallationError.invalidBundle("Invalid extension ID") }
        return try BundleValidator.contained("\(id)/\(version)/ManufacturerSupport.app", in: root.appendingPathComponent("Extensions"))
    }
    private func verifiedBundle(id: String, version: ExtensionVersion) throws -> ValidatedBundle {
        let bundle = try BundleValidator.validate(bundleURL(id: id, version: version), compatibility: compatibility)
        guard bundle.manifest.id == id, bundle.manifest.version == version else { throw InstallationError.invalidBundle("Stored identity mismatch") }
        try trust.verify(bundle)
        return bundle
    }
}
