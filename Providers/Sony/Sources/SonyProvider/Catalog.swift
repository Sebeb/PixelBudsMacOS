import Foundation
import HeadphoneCore

/// One eligible WH or WF model from Sony's Sound Connect compatibility list.
public struct SonyModel: Sendable, Equatable {
    public var code: String
    /// Official product name where Sony's list gives one, e.g. "LinkBuds Clip".
    public var productName: String?
    public var group: String
    /// Family upstream reports for the model; nil means no reliable mapping is known.
    public var upstreamFamily: MDRFamily?
    public var upstreamProtocol: String?
    /// Evidence of the model having run through libmdr, which is what this extension wraps.
    public var upstreamEvidence: String

    public var isHeadset: Bool { code.hasPrefix("WH-") }
    public var profileID: String { "sony." + code.lowercased() }
    public var displayName: String { productName.map { "\($0) (\(code))" } ?? code }
}

public enum Catalog {
    public static let extensionID = "com.kshmlg.extension.sony-headphones"
    public static let publisherID = "com.kshmlg"
    public static let version = ExtensionVersion(0, 1, 5)
    public static let executable = "SonyHeadphonesExtension"
    public static let v1FamilyID = "sony.mdr-v1-family"
    public static let v2FamilyID = "sony.mdr-v2-family"

    static func m(_ code: String, _ name: String? = nil, _ group: String, _ family: MDRFamily? = nil,
                  _ proto: String? = nil, _ evidence: String = "none") -> SonyModel {
        SonyModel(code: code, productName: name, group: group, upstreamFamily: family, upstreamProtocol: proto, upstreamEvidence: evidence)
    }

    static let capture = "upstream replay capture in SonyHeadphonesClient tests/, replayed through this extension"
    static let report = "upstream user or maintainer report (SonyHeadphonesClient README / docs/device-support)"

    /// Sony Sound Connect compatible WH/WF models (sony.ca article 00346846, September 2026).
    /// The family column is upstream evidence only and never chooses the protocol: the
    /// service UUID the device exposes does.
    public static let models: [SonyModel] = [
        m("WH-1000XM2", nil, "1000X"),
        m("WH-1000XM3", nil, "1000X", .v1, "0x4010", capture),
        m("WH-1000XM4", nil, "1000X", nil, nil, report),
        m("WH-1000XM4C", nil, "1000X"),
        m("WH-1000XM5", nil, "1000X", nil, nil, report),
        m("WH-1000XM6", nil, "1000X", nil, nil, report),
        m("WH-1000XX", "1000X THE COLLEXION", "1000X"),
        m("WF-1000X", nil, "1000X"),
        m("WF-1000XM3", nil, "1000X"),
        m("WF-1000XM4", nil, "1000X"),
        m("WF-1000XM5", nil, "1000X", .v2, nil, "upstream capture (initialization incomplete in replay) and maintainer support"),
        m("WF-1000XM6", nil, "1000X", nil, nil, report),
        m("WF-L900", "LinkBuds", "LinkBuds"),
        m("WF-L900UC", "LinkBuds UC", "LinkBuds"),
        m("WF-L910", "LinkBuds Open", "LinkBuds", nil, nil, report),
        m("WF-LC900", "LinkBuds Clip", "LinkBuds", .v2, "0x03003015", capture),
        m("WF-LS900N", "LinkBuds S", "LinkBuds", nil, nil, report),
        m("WF-LS910N", "LinkBuds Fit", "LinkBuds"),
        m("WF-C500", nil, "Everyday"),
        m("WF-C510", nil, "Everyday", nil, nil, report),
        m("WF-C700N", nil, "Everyday", .v2, "0x03000015", report),
        m("WF-C710N", nil, "Everyday"),
        m("WH-CH520", nil, "Everyday"),
        m("WH-CH530", nil, "Everyday"),
        m("WH-CH700N", nil, "Everyday"),
        m("WH-CH720N", nil, "Everyday", nil, nil, report),
        m("WH-CH730N", nil, "Everyday"),
        m("WF-H800", nil, "h.ear"),
        m("WH-H800", nil, "h.ear"),
        m("WH-H810", nil, "h.ear"),
        m("WH-H900N", nil, "h.ear"),
        m("WH-H910N", nil, "h.ear"),
        m("WF-SP700N", nil, "Sports/Extra Bass/ULT"),
        m("WF-SP800N", nil, "Sports/Extra Bass/ULT"),
        m("WF-SP900", nil, "Sports/Extra Bass/ULT"),
        m("WH-XB700", nil, "Sports/Extra Bass/ULT"),
        m("WH-XB900N", nil, "Sports/Extra Bass/ULT"),
        m("WH-XB910N", nil, "Sports/Extra Bass/ULT"),
        m("WH-ULT900N", "ULT WEAR", "Sports/Extra Bass/ULT"),
        m("WF-G700N", "INZONE Buds", "INZONE"),
        m("WH-G910N", "INZONE H9 II", "INZONE"),
    ]

    /// Identity reported by the device at handshake. Only exact model codes or Sony's own
    /// product names match; anything else stays on the family profile.
    public static func model(reportedName: String) -> SonyModel? {
        let name = reportedName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return models.first { $0.code.lowercased() == name || $0.productName?.lowercased() == name }
    }

    static func art(_ file: String, _ label: String) -> ArtworkReference {
        ArtworkReference(path: "Artwork/\(file)", isTemplate: true, accessibilityLabel: label)
    }

    static func productArtwork(_ model: SonyModel) -> ArtworkReference {
        return ArtworkReference(path: "Artwork/\(model.code)-Product.png", isTemplate: false,
                                accessibilityLabel: model.displayName)
    }

    public static func components(headset: Bool, caseBattery: Bool = true, model: SonyModel? = nil) -> [ComponentDescriptor] {
        if let model, model.isHeadset == headset {
            // Discovery owns topology; confirmed identity supplies appearance only.
            if headset {
                return [.init(id: "headset", role: .headset, name: "Headphones",
                              menuBarArtwork: art("\(model.code)-Headset.svg", model.displayName),
                              popupArtwork: productArtwork(model))]
            }
            var list: [ComponentDescriptor] = [
                .init(id: "left", role: .left, name: "Left", menuBarArtwork: art("\(model.code)-Left.svg", "Left earbud"),
                      popupArtwork: .init(path: "Artwork/\(model.code)-Left-Product.png", accessibilityLabel: "Left earbud")),
                .init(id: "right", role: .right, name: "Right", menuBarArtwork: art("\(model.code)-Right.svg", "Right earbud"),
                      popupArtwork: .init(path: "Artwork/\(model.code)-Right-Product.png", accessibilityLabel: "Right earbud")),
            ]
            if caseBattery {
                list.append(.init(id: "case", role: .caseUnit, name: "Case", menuBarArtwork: art("\(model.code)-Case.svg", "Charging case"),
                                  popupArtwork: .init(path: "Artwork/\(model.code)-Case-Product.png", accessibilityLabel: "Charging case")))
            }
            return list
        }
        if headset {
            return [.init(id: "headset", role: .headset, name: "Headphones",
                          menuBarArtwork: art("Placeholder-Headset.svg", "Headphones"),
                          popupArtwork: art("Placeholder-Headset.svg", "Headphones"))]
        }
        var list: [ComponentDescriptor] = [
            .init(id: "left", role: .left, name: "Left", menuBarArtwork: art("Placeholder-Left.svg", "Left earbud"),
                  popupArtwork: art("Placeholder-Left.svg", "Left earbud")),
            .init(id: "right", role: .right, name: "Right", menuBarArtwork: art("Placeholder-Right.svg", "Right earbud"),
                  popupArtwork: art("Placeholder-Right.svg", "Right earbud")),
        ]
        if caseBattery {
            list.append(.init(id: "case", role: .caseUnit, name: "Case", menuBarArtwork: art("Placeholder-Case.svg", "Charging case"),
                              popupArtwork: art("Placeholder-Case.svg", "Charging case")))
        }
        return list
    }

    /// Catalog rows carry no feature descriptors: Sony devices advertise their functions, and
    /// a session builds descriptors from that discovery instead of from the model name.
    public static func profile(_ model: SonyModel) -> ModelProfile {
        return ModelProfile(id: model.profileID, manufacturer: "Sony", name: model.displayName, verification: .untested,
                            components: components(headset: model.isHeadset, model: model), features: [],
                            menuBarArtwork: self.art("\(model.code)-\(model.isHeadset ? "Headset" : "Left").svg", model.displayName),
                            popupArtwork: productArtwork(model))
    }

    public static func familyProfile(_ family: MDRFamily) -> ModelProfile {
        let name = "Sony headphones (MDR \(family.rawValue), model unconfirmed)"
        return ModelProfile(id: family == .v1 ? v1FamilyID : v2FamilyID, manufacturer: "Sony", name: name, verification: .untested,
                            components: [], features: [],
                            menuBarArtwork: art("Placeholder-Headset.svg", name), popupArtwork: art("Placeholder-Headset.svg", name))
    }

    public static var profiles: [ModelProfile] { models.map(profile) + [familyProfile(.v1), familyProfile(.v2)] }

    /// Service UUIDs pick the protocol family; the model is confirmed from the handshake.
    public static var matchingRules: [MatchRule] {
        [MatchRule(modelID: v2FamilyID, serviceIDs: [SonyService.v2]),
         MatchRule(modelID: v1FamilyID, serviceIDs: [SonyService.v1])]
    }

    public static var manifest: ExtensionManifest {
        ExtensionManifest(id: extensionID, publisherID: publisherID, name: "Sony Headphones", version: version,
                          transportServices: [SonyService.v2, SonyService.v1], executable: executable,
                          models: profiles, matchingRules: matchingRules)
    }

    public static func profileModel(id: String) -> SonyModel? { models.first { $0.profileID == id } }

    // Feature identifiers beyond the common vocabulary.
    public static let ambientLevelFeature = extensionID + ".ambientLevel"
    public static let focusOnVoiceFeature = extensionID + ".focusOnVoice"
    public static let adaptiveAmbientFeature = extensionID + ".adaptiveAmbient"
    public static let customEqualizerFeature = extensionID + ".equalizerBands"
    public static let clearBassFeature = extensionID + ".clearBass"
    public static let dseeFeature = extensionID + ".dsee"
    public static let voiceGuidanceFeature = extensionID + ".voiceGuidance"
}
