import Foundation
import HeadphoneCore

/// Stable presentation identities. Unknown provider modes still retain their ID and name.
struct NoiseMode: Hashable, Codable, Identifiable {
    let id: String
    var name: String
    var category: String
    var rawValue: Int { [Self.unknown.id, Self.off.id, Self.active.id, Self.aware.id, Self.adaptive.id].firstIndex(of: id) ?? 0 }
    init(id: String, name: String, category: String) { self.id = id; self.name = name; self.category = category }
    init?(rawValue: Int) {
        let legacy = [Self.unknown, .off, .active, .aware, .adaptive]
        guard legacy.indices.contains(rawValue) else { return nil }
        self = legacy[rawValue]
    }
    static let unknown = Self(id: "unknown", name: "Unknown", category: "unknown")
    static let off = Self(id: "off", name: "Off", category: "off")
    static let active = Self(id: "cancellation", name: "Noise Cancellation", category: "cancellation")
    static let aware = Self(id: "transparency", name: "Transparency", category: "transparency")
    static let adaptive = Self(id: "adaptive", name: "Adaptive", category: "adaptive")
}

struct PresentationModel: Codable, Equatable {
    var id: String
    var displayName: String
    var supportsAdaptiveAnc: Bool
    init(id: String, displayName: String, supportsAdaptiveAnc: Bool = false) {
        self.id = id; self.displayName = displayName; self.supportsAdaptiveAnc = supportsAdaptiveAnc
    }
    init(profile: ModelProfile) {
        self.init(id: profile.id, displayName: profile.name,
            supportsAdaptiveAnc: profile.features.contains { $0.id == CommonFeature.noiseControl && $0.noiseModes.contains { $0.category == "adaptive" } })
    }
    static let unknown = Self(id: "unknown", displayName: "Headphones")
    init(from decoder: Decoder) throws {
        if let legacy = try? decoder.singleValueContainer().decode(String.self) {
            // Legacy model markers remain recoverable data, never capability evidence.
            self.init(id: legacy, displayName: "Headphones")
        } else {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            self.init(id: try fields.decode(String.self, forKey: .id),
                displayName: try fields.decode(String.self, forKey: .displayName),
                supportsAdaptiveAnc: try fields.decode(Bool.self, forKey: .supportsAdaptiveAnc))
        }
    }
}

enum FindTarget { case stop, right, left, both }
struct ProviderCommandError: Error, LocalizedError, CustomStringConvertible {
    var errorDescription: String? { description }
    var description: String
    var retryable = false
}

