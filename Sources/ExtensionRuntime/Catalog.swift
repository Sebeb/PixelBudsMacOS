import Foundation
import CryptoKit
import HeadphoneCore

public struct CatalogRelease: Codable, Sendable {
    public var extensionID: String
    public var publisherID: String
    public var version: ExtensionVersion
    public var bundleSHA256: String
    public var packageURL: URL?
    public var manifest: ExtensionManifest
    public init(extensionID: String, publisherID: String, version: ExtensionVersion, bundleSHA256: String,
                packageURL: URL? = nil, manifest: ExtensionManifest) {
        self.extensionID = extensionID; self.publisherID = publisherID; self.version = version
        self.bundleSHA256 = bundleSHA256; self.packageURL = packageURL; self.manifest = manifest
    }
}
public struct ExtensionCatalog: Codable, Sendable {
    public var schemaVersion: Int
    public var sequence: UInt64
    public var expiresAt: Date
    public var releases: [CatalogRelease]
    public init(schemaVersion: Int = 1, sequence: UInt64, expiresAt: Date, releases: [CatalogRelease]) {
        self.schemaVersion = schemaVersion; self.sequence = sequence; self.expiresAt = expiresAt; self.releases = releases
    }
}
public struct SignedCatalog: Codable, Sendable {
    public var keyID: String
    public var payload: Data
    public var signature: Data
    public init(keyID: String, payload: Data, signature: Data) {
        self.keyID = keyID; self.payload = payload; self.signature = signature
    }
}
public protocol CatalogSource: Sendable { func fetch() async throws -> SignedCatalog }
public protocol CatalogAuthenticator: Sendable { func authenticate(_ document: SignedCatalog) throws -> ExtensionCatalog }
public struct Ed25519CatalogAuthenticator: CatalogAuthenticator {
    public let trustedKeys: [String: Data]
    public init(trustedKeys: [String: Data]) { self.trustedKeys = trustedKeys }
    public func authenticate(_ document: SignedCatalog) throws -> ExtensionCatalog {
        guard let bytes = trustedKeys[document.keyID],
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes),
              key.isValidSignature(document.signature, for: document.payload) else { throw InstallationError.signatureRejected }
        let catalog = try JSONDecoder().decode(ExtensionCatalog.self, from: document.payload)
        guard catalog.schemaVersion == 1 else { throw InstallationError.invalidBundle("Unknown catalog schema") }
        for release in catalog.releases {
            guard release.extensionID == release.manifest.id, release.publisherID == release.manifest.publisherID,
                  release.version == release.manifest.version,
                  release.bundleSHA256.count == 64, release.bundleSHA256.allSatisfy({ $0.isHexDigit }) else {
                throw InstallationError.invalidBundle("Invalid catalog release")
            }
        }
        return catalog
    }
}
public struct VerifiedCatalog: Sendable {
    public let catalog: ExtensionCatalog
    public let isExpired: Bool
    public func release(extensionID: String, version: ExtensionVersion) throws -> VerifiedRelease {
        guard !isExpired, catalog.expiresAt > Date(), let release = catalog.releases.first(where: { $0.extensionID == extensionID && $0.version == version }) else {
            throw InstallationError.catalogUnavailable
        }
        return VerifiedRelease(release: release, expiresAt: catalog.expiresAt)
    }
}
public struct VerifiedRelease: Sendable {
    public let release: CatalogRelease
    public let expiresAt: Date
}

/// No feed is invented. Without a configured source refresh reports catalogUnavailable.
private struct CatalogHighWater: Codable {
    let sequence: UInt64
    let digest: Data
}
public actor CatalogStore {
    private var highWaterURL: URL { cacheURL.appendingPathExtension("highwater") }
    private let cacheURL: URL
    private let source: (any CatalogSource)?
    private let authenticator: any CatalogAuthenticator
    public init(cacheURL: URL, source: (any CatalogSource)? = nil, authenticator: any CatalogAuthenticator) {
        self.cacheURL = cacheURL; self.source = source; self.authenticator = authenticator
    }
    public func cached(now: Date = Date()) throws -> VerifiedCatalog? {
        guard FileManager.default.fileExists(atPath: cacheURL.path) else { return nil }
        let signed = try JSONDecoder().decode(SignedCatalog.self, from: Data(contentsOf: cacheURL))
        let catalog = try authenticator.authenticate(signed)
        try retainHighWater(catalog, payload: signed.payload)
        return VerifiedCatalog(catalog: catalog, isExpired: catalog.expiresAt <= now)
    }
    public func refresh(now: Date = Date()) async throws -> VerifiedCatalog {
        guard let source else { throw InstallationError.catalogUnavailable }
        let document = try await source.fetch()
        let catalog = try authenticator.authenticate(document)
        guard catalog.expiresAt > now else { throw InstallationError.catalogUnavailable }
        // A damaged cache or a retired signing key cannot veto newly authenticated metadata.
        // The independent local high-water record survives either condition.
        _ = try? cached(now: now)
        try retainHighWater(catalog, payload: document.payload)
        try JSONEncoder().encode(document).write(to: cacheURL, options: .atomic)
        return VerifiedCatalog(catalog: catalog, isExpired: false)
    }
    private func retainHighWater(_ catalog: ExtensionCatalog, payload: Data) throws {
        let digest = Data(SHA256.hash(data: payload))
        if FileManager.default.fileExists(atPath: highWaterURL.path) {
            let previous = try JSONDecoder().decode(CatalogHighWater.self, from: Data(contentsOf: highWaterURL))
            guard catalog.sequence >= previous.sequence else { throw InstallationError.downgradeDenied }
            if catalog.sequence == previous.sequence {
                guard digest == previous.digest else { throw InstallationError.signatureRejected }
                return
            }
        }
        try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(CatalogHighWater(sequence: catalog.sequence, digest: digest)).write(to: highWaterURL, options: .atomic)
    }

}

public enum BundleDigest {
    /// Canonical digest over sorted relative paths, entry kinds and length-prefixed bytes.
    /// This is a directory-package digest, not the checksum of an archive download.
    public static func sha256(_ root: URL) throws -> String {
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        try BundleValidator.validateTree(root)
        guard let enumerator = FileManager.default.enumerator(atPath: root.path) else {
            throw InstallationError.invalidBundle("Unreadable package")
        }
        let paths = enumerator.allObjects.compactMap { $0 as? String }.sorted()
        var hash = SHA256()
        func add(_ bytes: Data) {
            var length = UInt64(bytes.count).bigEndian
            withUnsafeBytes(of: &length) { hash.update(data: Data($0)) }
            hash.update(data: bytes)
        }
        for path in paths {
            let file = root.appendingPathComponent(path)
            add(Data(path.utf8))
            let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            if values.isSymbolicLink == true {
                add(Data("link".utf8)); add(Data(try FileManager.default.destinationOfSymbolicLink(atPath: file.path).utf8))
            } else if values.isDirectory == true { add(Data("directory".utf8)) }
            else { add(Data("file".utf8)); add(try Data(contentsOf: file)) }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
