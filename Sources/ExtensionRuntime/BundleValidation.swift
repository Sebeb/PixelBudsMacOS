import Foundation
import Darwin
import Security
import HeadphoneCore

public enum InstallationError: Error, Equatable {
    case invalidBundle(String), untrustedPublisher, signatureRejected, developerPathDenied
    case alreadyInstalled, downgradeDenied, notInstalled, disabled, transactionInProgress, catalogUnavailable
}

public struct ValidatedBundle: Sendable {
    public let url: URL
    public let manifest: ExtensionManifest
    public var executableURL: URL { url.appendingPathComponent("Contents/MacOS/" + manifest.executable) }
    public func artworkURL(_ artwork: ArtworkReference) throws -> URL {
        try BundleValidator.contained(artwork.path, in: url.appendingPathComponent("Contents/Resources"))
    }
}

public enum BundleValidator {
    public static let manifestPath = "Contents/Resources/extension-manifest.json"
    public static func validate(_ bundle: URL, compatibility: HostCompatibility) throws -> ValidatedBundle {
        guard bundle.pathExtension == "app" else { throw InstallationError.invalidBundle("Expected .app bundle") }
        try validateTree(bundle)
        let manifestURL = try contained(manifestPath, in: bundle)
        let manifest = try JSONDecoder().decode(ExtensionManifest.self, from: Data(contentsOf: manifestURL))
        guard safeID(manifest.id), safeID(manifest.publisherID), manifest.version.major >= 0,
              manifest.version.minor >= 0, manifest.version.patch >= 0,
              !manifest.executable.isEmpty, !manifest.executable.contains("/"), manifest.executable != ".", manifest.executable != ".."
        else { throw InstallationError.invalidBundle("Invalid identity, version or executable") }
        _ = try compatibility.negotiate(manifest)
        let executable = try contained("Contents/MacOS/" + manifest.executable, in: bundle)
        guard FileManager.default.isExecutableFile(atPath: executable.path),
              (try executable.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true
        else { throw InstallationError.invalidBundle("Missing executable") }
        let infoURL = try contained("Contents/Info.plist", in: bundle)
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: infoURL), format: nil) as? [String: Any]
        guard info?["CFBundleIdentifier"] as? String == manifest.id,
              info?["CFBundleExecutable"] as? String == manifest.executable,
              info?["CFBundlePackageType"] as? String == "APPL"
        else { throw InstallationError.invalidBundle("Info.plist identity mismatch") }
        guard Set(manifest.models.map(\.id)).count == manifest.models.count,
              manifest.matchingRules.allSatisfy({ rule in manifest.models.contains { $0.id == rule.modelID } })
        else { throw InstallationError.invalidBundle("Invalid model references") }
        for model in manifest.models {
            guard Set(model.components.map(\.id)).count == model.components.count,
                  Set(model.features.map(\.id)).count == model.features.count else {
                throw InstallationError.invalidBundle("Duplicate profile descriptors")
            }
            for feature in model.features {
                guard feature.id.hasPrefix("common.") || feature.id.hasPrefix(manifest.id + ".") else {
                    throw InstallationError.invalidBundle("Feature must be namespaced")
                }
            }
            guard Set(model.artworkVariants.map(\.id)).count == model.artworkVariants.count,
                  model.artworkVariants.allSatisfy({ !$0.id.isEmpty }) else {
                throw InstallationError.invalidBundle("Invalid artwork variant IDs")
            }
            for variant in model.artworkVariants {
                guard Set(variant.components.map(\.id)).count == variant.components.count,
                      Set(variant.components.map(\.id)).isSubset(of: Set(model.components.map(\.id))) else {
                    throw InstallationError.invalidBundle("Invalid variant components")
                }
            }
            let variantArt = model.artworkVariants.flatMap { variant in
                [variant.menuBarArtwork, variant.popupArtwork] + variant.components.flatMap { [$0.menuBarArtwork, $0.popupArtwork] }
            }
            let art = [model.menuBarArtwork, model.popupArtwork] + model.components.flatMap { [$0.menuBarArtwork, $0.popupArtwork] } + variantArt
            for reference in art.compactMap({ $0 }) {
                let url = try contained(reference.path, in: bundle.appendingPathComponent("Contents/Resources"))
                guard (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else {
                    throw InstallationError.invalidBundle("Missing artwork")
                }
            }
        }
        return ValidatedBundle(url: bundle, manifest: manifest)
    }
    public static func safeID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 160 && value.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }
        }
    }
    public static func contained(_ path: String, in root: URL) throws -> URL {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == ".." || $0.isEmpty }) else {
            throw InstallationError.invalidBundle("Unsafe relative path")
        }
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let result = root.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
        guard result.path.hasPrefix(resolvedRoot.path + "/") else { throw InstallationError.invalidBundle("Path escapes bundle") }
        return result
    }
    static func validateTree(_ root: URL) throws {
        let resolved = root.resolvingSymlinksInPath().standardizedFileURL
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]) else {
            throw InstallationError.invalidBundle("Unreadable bundle")
        }
        for case let file as URL in enumerator {
            let target = file.resolvingSymlinksInPath().standardizedFileURL
            guard target.path.hasPrefix(resolved.path + "/") else { throw InstallationError.invalidBundle("Symlink escapes bundle") }
            let values = try target.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
            guard values.isRegularFile == true || values.isDirectory == true else { throw InstallationError.invalidBundle("Unsupported file type") }
        }
    }
}

public protocol BundleTrustVerifier: Sendable {
    func verify(_ bundle: ValidatedBundle) throws
}

/// Developer builds are explicitly restricted to one selected source/store directory.
public struct DeveloperFixtureTrust: BundleTrustVerifier {
    public let allowedRoots: [URL]
    public init(allowedRoots: [URL]) { self.allowedRoots = allowedRoots }
    public func verify(_ bundle: ValidatedBundle) throws {
        let path = bundle.url.resolvingSymlinksInPath().path
        guard allowedRoots.contains(where: { path.hasPrefix($0.resolvingSymlinksInPath().path + "/") }) else {
            throw InstallationError.developerPathDenied
        }
    }
}

/// Release imports require an approved publisher, valid hardened signature and Gatekeeper assessment.
public struct ReleaseBundleTrust: BundleTrustVerifier {
    public let approvedPublisherTeams: [String: String]
    public let approvedExtensionPublishers: [String: String]
    public init(approvedPublisherTeams: [String: String], approvedExtensionPublishers: [String: String]) {
        self.approvedPublisherTeams = approvedPublisherTeams; self.approvedExtensionPublishers = approvedExtensionPublishers
    }
    public func verify(_ bundle: ValidatedBundle) throws {
        guard let team = approvedPublisherTeams[bundle.manifest.publisherID],
              approvedExtensionPublishers[bundle.manifest.id].map({ $0 == bundle.manifest.publisherID }) ?? true else {
            throw InstallationError.untrustedPublisher
        }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle.url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures), nil) == errSecSuccess
        else { throw InstallationError.signatureRejected }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let info = information as? [String: Any], info[kSecCodeInfoTeamIdentifier as String] as? String == team,
              info[kSecCodeInfoIdentifier as String] as? String == bundle.manifest.id,
              let flags = info[kSecCodeInfoFlags as String] as? UInt32, flags & 0x10000 != 0
        else { throw InstallationError.signatureRejected }
        let assessment = Process()
        assessment.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
        assessment.arguments = ["--assess", "--type", "execute", bundle.url.path]
        assessment.standardOutput = FileHandle.nullDevice; assessment.standardError = FileHandle.nullDevice
        try assessment.run()
        let completed = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { assessment.waitUntilExit(); completed.signal() }
        if completed.wait(timeout: .now() + 30) == .timedOut {
            assessment.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                if assessment.isRunning { kill(assessment.processIdentifier, SIGKILL) }
            }
            throw InstallationError.signatureRejected
        }
        guard assessment.terminationStatus == 0 else { throw InstallationError.signatureRejected }
    }
}
