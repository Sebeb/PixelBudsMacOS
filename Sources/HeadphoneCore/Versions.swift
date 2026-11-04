import Foundation

public struct ExtensionVersion: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public init(_ major: Int, _ minor: Int, _ patch: Int) {
        self.major = major; self.minor = minor; self.patch = patch
    }
    public var description: String { "\(major).\(minor).\(patch)" }
    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

public struct MatchRule: Codable, Equatable, Sendable {
    public var modelID: String
    public var manufacturerID: String?
    public var productID: String?
    public var serviceIDs: [String]
    public init(modelID: String, manufacturerID: String? = nil, productID: String? = nil, serviceIDs: [String] = []) {
        self.modelID = modelID; self.manufacturerID = manufacturerID
        self.productID = productID; self.serviceIDs = serviceIDs
    }
    public func matches(_ device: DeviceIdentity) -> Bool {
        guard manufacturerID != nil || productID != nil || !serviceIDs.isEmpty else { return false }
        return (manufacturerID == nil || device.manufacturerID?.lowercased() == manufacturerID?.lowercased())
            && (productID == nil || device.productID?.lowercased() == productID?.lowercased())
            && Set(serviceIDs.map { $0.lowercased() }).isSubset(of: Set(device.serviceIDs.map { $0.lowercased() }))
    }
}

public struct ExtensionManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: String
    public var publisherID: String
    public var name: String
    public var version: ExtensionVersion
    public var protocolVersions: [Int]
    public var minimumHostVersion: ExtensionVersion
    public var minimumOSVersion: ExtensionVersion
    public var architectures: [String]
    public var requiredServices: [String]
    public var transportServices: [String]
    public var executable: String
    public var models: [ModelProfile]
    public var matchingRules: [MatchRule]
    public init(schemaVersion: Int = 1, id: String, publisherID: String, name: String,
                version: ExtensionVersion, protocolVersions: [Int] = [1],
                minimumHostVersion: ExtensionVersion = .init(1, 0, 0),
                minimumOSVersion: ExtensionVersion = .init(14, 0, 0),
                architectures: [String] = ["arm64", "x86_64"], requiredServices: [String] = [],
                transportServices: [String] = [], executable: String,
                models: [ModelProfile], matchingRules: [MatchRule] = []) {
        self.schemaVersion = schemaVersion; self.id = id; self.publisherID = publisherID
        self.name = name; self.version = version; self.protocolVersions = protocolVersions
        self.minimumHostVersion = minimumHostVersion; self.minimumOSVersion = minimumOSVersion
        self.architectures = architectures; self.requiredServices = requiredServices
        self.transportServices = transportServices; self.executable = executable
        self.models = models; self.matchingRules = matchingRules
    }
}

public struct HostCompatibility: Sendable {
    public var version: ExtensionVersion
    public var osVersion: ExtensionVersion
    public var architecture: String
    public var protocolVersions: [Int]
    public var services: Set<String>
    public init(version: ExtensionVersion, osVersion: ExtensionVersion, architecture: String,
                protocolVersions: [Int] = [1], services: Set<String> = []) {
        self.version = version; self.osVersion = osVersion; self.architecture = architecture
        self.protocolVersions = protocolVersions; self.services = services
    }
    public func negotiate(_ manifest: ExtensionManifest) throws -> Int {
        guard manifest.schemaVersion == 1, manifest.minimumHostVersion <= version,
              manifest.minimumOSVersion <= osVersion, manifest.architectures.contains(architecture),
              Set(manifest.requiredServices).isSubset(of: services),
              let wire = Set(protocolVersions).intersection(manifest.protocolVersions).max()
        else { throw CompatibilityError.requiresCompatibleHost }
        return wire
    }
}
public enum CompatibilityError: Error { case requiresCompatibleHost }
