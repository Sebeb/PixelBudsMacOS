import Foundation
import HeadphoneCore
import GalaxyBudsProtocol

/// Declarative model inventory and per-model feature descriptors. The manifest the host
/// reads is generated from this file (`GalaxyBudsExtension --emit-manifest`).
public enum Catalog {
    public static let extensionID = "com.kshmlg.extension.galaxy-buds"
    public static let publisherID = "com.kshmlg"
    public static let version = ExtensionVersion(0, 1, 5)
    public static let executable = "GalaxyBudsExtension"
    public static let ambientLevelFeature = extensionID + ".ambientLevel"

    /// Session-time fallback when a model cannot be confirmed from the buds' own report.
    public static let sppNewFamilyID = "samsung.galaxy-buds.sppnew-family"
    public static let standardFamilyID = "samsung.galaxy-buds.spp-family"

    public static func profileID(_ model: GalaxyModel) -> String {
        switch model {
        case .buds: "samsung.galaxy-buds"
        case .budsPlus: "samsung.galaxy-buds-plus"
        case .budsLive: "samsung.galaxy-buds-live"
        case .budsPro: "samsung.galaxy-buds-pro"
        case .buds2: "samsung.galaxy-buds2"
        case .buds2Pro: "samsung.galaxy-buds2-pro"
        case .buds3: "samsung.galaxy-buds3"
        case .buds3Pro: "samsung.galaxy-buds3-pro"
        case .buds4: "samsung.galaxy-buds4"
        case .buds4Pro: "samsung.galaxy-buds4-pro"
        case .budsFE: "samsung.galaxy-buds-fe"
        case .budsCore: "samsung.galaxy-buds-core"
        case .buds3FE: "samsung.galaxy-buds3-fe"
        }
    }

    public static func name(_ model: GalaxyModel) -> String {
        switch model {
        case .buds: "Galaxy Buds"
        case .budsPlus: "Galaxy Buds+"
        case .budsLive: "Galaxy Buds Live"
        case .budsPro: "Galaxy Buds Pro"
        case .buds2: "Galaxy Buds2"
        case .buds2Pro: "Galaxy Buds2 Pro"
        case .buds3: "Galaxy Buds3"
        case .buds3Pro: "Galaxy Buds3 Pro"
        case .buds4: "Galaxy Buds4"
        case .buds4Pro: "Galaxy Buds4 Pro"
        case .budsFE: "Galaxy Buds FE"
        case .budsCore: "Galaxy Buds Core"
        case .buds3FE: "Galaxy Buds3 FE"
        }
    }

    public static func modelCode(_ model: GalaxyModel) -> String {
        switch model {
        case .buds: "SM-R170"
        case .budsPlus: "SM-R175"
        case .budsLive: "SM-R180"
        case .budsPro: "SM-R190"
        case .buds2: "SM-R177"
        case .buds2Pro: "SM-R510"
        case .buds3: "SM-R530"
        case .buds3Pro: "SM-R630"
        case .buds4: "SM-R540"
        case .buds4Pro: "SM-R640"
        case .budsFE: "SM-R400N"
        case .budsCore: "SM-R410"
        case .buds3FE: "SM-R420"
        }
    }

    public static var inScopeModels: [GalaxyModel] { GalaxyModel.allCases.filter(\.isInScope) }

    static func art(_ file: String, _ label: String) -> ArtworkReference {
        ArtworkReference(path: "Artwork/\(file)", isTemplate: true, accessibilityLabel: label)
    }

    static func artworkStem(_ model: GalaxyModel) -> String? {
        switch model {
        case .buds: "Buds"
        case .budsPlus: "BudsPlus"
        case .budsLive: "BudsLive"
        case .budsPro: "BudsPro"
        case .buds2: "Buds2"
        case .buds2Pro: "Buds2Pro"
        case .buds3: "Buds3"
        case .buds3Pro: "Buds3Pro"
        case .buds4: "Buds4"
        case .buds4Pro: "Buds4Pro"
        case .budsFE, .budsCore, .buds3FE: nil
        }
    }

    static func components(caseBattery: Bool, artworkStem: String? = nil) -> [ComponentDescriptor] {
        let stem = artworkStem ?? "Placeholder"
        func photo(_ role: String, _ label: String) -> ArtworkReference? {
            artworkStem.map { .init(path: "Artwork/\($0)-\(role)-Product.png", accessibilityLabel: label) }
        }
        var list: [ComponentDescriptor] = [
            .init(id: "left", role: .left, name: "Left", menuBarArtwork: art("\(stem)-Left.svg", "Left earbud"),
                  popupArtwork: photo("Left", "Left earbud")),
            .init(id: "right", role: .right, name: "Right", menuBarArtwork: art("\(stem)-Right.svg", "Right earbud"),
                  popupArtwork: photo("Right", "Right earbud")),
        ]
        if caseBattery {
            list.append(.init(id: "case", role: .caseUnit, name: "Case",
                              menuBarArtwork: art("\(stem)-Case.svg", "Charging case"),
                              popupArtwork: photo("Case", "Charging case")))
        }
        return list
    }

    /// Implemented features are experimental: decoded from documented layouts and tested on
    /// synthetic frames only. None has been observed on hardware.
    public static func features(for capabilities: Capabilities) -> [FeatureDescriptor] {
        guard capabilities.writable else { return [] }
        var list: [FeatureDescriptor] = []
        let off = NoiseModeDescriptor(id: "off", name: "Off", category: "off")
        let anc = NoiseModeDescriptor(id: "noiseCancelling", name: "Noise cancelling", category: "cancellation")
        let ambient = NoiseModeDescriptor(id: "ambient", name: "Ambient sound", category: "transparency")
        let modes: [NoiseModeDescriptor]
        switch capabilities.noiseControl {
        case .none: modes = []
        case .ambientToggle: modes = [off, ambient]
        case .ancToggle: modes = [off, anc]
        case .modes: modes = [off, anc, ambient]
        }
        if !modes.isEmpty {
            list.append(.init(id: CommonFeature.noiseControl, name: "Noise control", verification: .experimental,
                              access: .readWrite, editor: .choice, choices: modes.map { .init(id: $0.id, name: $0.name) },
                              noiseModes: modes))
        }
        if let maximum = capabilities.ambientLevelMaximum {
            list.append(.init(id: ambientLevelFeature, name: "Ambient sound level", verification: .experimental,
                              access: .readWrite, editor: .number,
                              range: .init(minimum: 0, maximum: Double(maximum), step: 1),
                              requiresFeatures: [CommonFeature.noiseControl]))
        }
        var presets: [ChoiceDescriptor] = [.init(id: "off", name: "Off")] + EqualizerPreset.allCases.map {
            .init(id: presetID($0), name: presetName($0))
        }
        // The custom table is reported but not written by this extension.
        if capabilities.customEqualizer { presets.append(.init(id: "custom", name: "Custom (set on phone)")) }
        list.append(.init(id: CommonFeature.equalizer, name: "Equalizer", verification: .experimental,
                          access: .readWrite, editor: .equalizer, choices: presets, section: .audio, groupID: CommonFeature.equalizer))
        list.append(.init(id: CommonFeature.touchControls, name: "Touch controls", verification: .experimental,
                          access: .readWrite, editor: .toggle))
        list.append(.init(id: CommonFeature.find, name: "Find earbuds", verification: .experimental,
                          access: .writeOnly, editor: .action, componentIDs: ["left", "right"], minimumSelections: 2))
        return list.map { feature in
            var feature = feature
            if feature.id == ambientLevelFeature {
                feature.summary = "Adjust how loudly you hear surrounding sounds."
            } else {
                feature.summary = CommonFeatureDescriptions.summary(for: feature)
            }
            return feature
        }
    }

    public static func presetID(_ preset: EqualizerPreset) -> String {
        switch preset {
        case .bassBoost: "bassBoost"
        case .soft: "soft"
        case .dynamic: "dynamic"
        case .clear: "clear"
        case .trebleBoost: "trebleBoost"
        }
    }

    static func presetName(_ preset: EqualizerPreset) -> String {
        switch preset {
        case .bassBoost: "Bass boost"
        case .soft: "Soft"
        case .dynamic: "Dynamic"
        case .clear: "Clear"
        case .trebleBoost: "Treble boost"
        }
    }

    /// The catalog shows the newest-revision feature set; a session re-resolves it against
    /// the revision the buds actually report.
    public static func profile(_ model: GalaxyModel, revision: Int = .max) -> ModelProfile {
        let stem = artworkStem(model)
        return ModelProfile(id: profileID(model), manufacturer: "Samsung", name: name(model), verification: .untested,
                     components: components(caseBattery: model != .buds, artworkStem: stem),
                     features: features(for: Capabilities(model: model, revision: revision)),
                     menuBarArtwork: art("\(stem ?? "Placeholder")-Left.svg", name(model)),
                     popupArtwork: stem.map { ArtworkReference(path: "Artwork/\($0)-Product.png",
                                                               accessibilityLabel: name(model)) })
    }

    public static func familyProfile(id: String) -> ModelProfile {
        let name = id == sppNewFamilyID ? "Galaxy Buds (Buds2 or newer, model unconfirmed)" : "Galaxy Buds (model unconfirmed)"
        return ModelProfile(id: id, manufacturer: "Samsung", name: name, verification: .untested,
                            components: components(caseBattery: true), features: [],
                            menuBarArtwork: art("Placeholder-Left.svg", name), popupArtwork: art("Placeholder-Case.svg", name))
    }

    public static var profiles: [ModelProfile] {
        inScopeModels.map { profile($0) } + [familyProfile(id: sppNewFamilyID), familyProfile(id: standardFamilyID)]
    }

    /// Only service UUIDs specific to Samsung are used for matching. The standard SPP UUID that
    /// Buds+, Buds Live and Buds Pro advertise is shared by unrelated devices, so those
    /// profiles are listed but never auto-matched until a verified identity source exists.
    public static var matchingRules: [MatchRule] {
        [MatchRule(modelID: profileID(.buds), serviceIDs: [ServiceUUID.legacy]),
         MatchRule(modelID: sppNewFamilyID, serviceIDs: [ServiceUUID.sppNew])]
    }

    public static var manifest: ExtensionManifest {
        ExtensionManifest(id: extensionID, publisherID: publisherID, name: "Galaxy Buds", version: version,
                          transportServices: [ServiceUUID.legacy, ServiceUUID.standardSPP, ServiceUUID.sppNew],
                          executable: executable, models: profiles, matchingRules: matchingRules)
    }

    public static func model(forProfileID id: String) -> GalaxyModel? {
        GalaxyModel.allCases.first { profileID($0) == id }
    }
}
