import Foundation
import HeadphoneCore
import GalaxyBudsProtocol

/// Eligibility, implementation and evidence kept separate from the profile's capability
/// descriptors. Shipped as Contents/Resources/support-matrix.json.
public struct SupportMatrix: Codable, Equatable, Sendable {
    public struct FeatureRow: Codable, Equatable, Sendable {
        public var id: String
        public var implementation: String
        public var evidence: [String]
        public var notes: String?
    }
    public struct ModelRow: Codable, Equatable, Sendable {
        public var profileID: String
        public var name: String
        public var modelCode: String
        public var deviceIDs: [Int]
        public var eligible: Bool?
        public var scope: String
        public var serviceUUID: String
        public var framing: String
        public var autoMatch: String
        public var implementation: String
        public var hardwareVerification: String
        public var artwork: String
        public var features: [FeatureRow]
        public var revisionRules: [String]
        public var notes: [String]
    }
    public var schema: String
    public var extensionID: String
    public var version: String
    public var generatedFrom: String
    public var sources: [String]
    public var models: [ModelRow]
}

extension SupportMatrix {
    static let upstream = "upstream-source: GalaxyBudsClient 754b6fd (GPL-3.0; facts only, see PROTOCOL_FACTS.md)"
    static let synthetic = "synthetic-vectors: unit tests built from our own frames, not captures"

    public static var current: SupportMatrix {
        SupportMatrix(
            schema: "provider-support-matrix/1", extensionID: Catalog.extensionID, version: Catalog.version.description,
            generatedFrom: "Providers/Samsung/Sources/GalaxyBudsProvider/Catalog.swift",
            sources: ["Reference/MANUFACTURER_SUPPORT.md", "Providers/Samsung/PROTOCOL_FACTS.md"],
            models: GalaxyModel.allCases.map(row))
    }

    static func row(_ model: GalaxyModel) -> ModelRow {
        let capabilities = Capabilities(model: model, revision: .max)
        let scope: String = switch model {
        case .budsFE, .buds3FE: "excluded: Fan Edition"
        case .budsCore: "excluded pending product decision: budget line, not FE"
        default: "mainline"
        }
        let autoMatch: String = switch model {
        case .buds: "service \(ServiceUUID.legacy)"
        case .budsPlus, .budsLive, .budsPro: "none: the standard SPP UUID is not Samsung-specific"
        default: model.isInScope ? "via \(Catalog.sppNewFamilyID), refined by the device ID in EXTENDED_STATUS_UPDATED" : "none"
        }
        let features = model.isInScope ? Catalog.features(for: capabilities).map { feature in
            FeatureRow(id: feature.id, implementation: "experimental", evidence: [upstream, synthetic], notes: note(feature.id, model))
        } : []
        var rules: [String] = []
        if model == .buds2 {
            rules = ["advanced touch lock payload from revision 4", "touch lock call bits from revision 7",
                     "charging bits in STATUS_UPDATED from revision 10"]
        }
        var notes = ["Firmware version is not decoded: the only known decoder uses a debug request this extension never sends."]
        if model == .buds { notes.append("Legacy framing; battery and wear are read-only, no writes are offered.") }
        return ModelRow(profileID: Catalog.profileID(model), name: Catalog.name(model), modelCode: Catalog.modelCode(model),
                        deviceIDs: model.deviceIDs.map(Int.init), eligible: model == .budsCore ? nil : model.isInScope,
                        scope: scope, serviceUUID: model.serviceUUID, framing: model.framing.rawValue, autoMatch: autoMatch,
                        implementation: model.isInScope ? "experimental" : "none", hardwareVerification: "none",
                        artwork: model.isInScope ? "generic role placeholder, no official artwork sourced" : "none",
                        features: features, revisionRules: rules, notes: notes)
    }

    static func note(_ feature: String, _ model: GalaxyModel) -> String? {
        switch feature {
        case CommonFeature.noiseControl:
            switch model {
            case .budsPlus: "SET_AMBIENT_MODE boolean; ambient or off only"
            case .budsLive: "SET_NOISE_REDUCTION boolean; ANC or off only"
            default: "NOISE_CONTROLS mode byte; adaptive mode is not offered (no upstream model enables it)"
            }
        case Catalog.ambientLevelFeature: "AMBIENT_VOLUME byte; acknowledgement echoes the value"
        case CommonFeature.equalizer: "EQUALIZER preset + 1, 0 for off; the custom table is display-only"
        case CommonFeature.touchControls: "LOCK_TOUCHPAD; advanced payload preserves reported per-gesture bits"
        case CommonFeature.find: "FIND_MY_EARBUDS_START/STOP; never replayed, ringing is not confirmable"
        default: nil
        }
    }
}
