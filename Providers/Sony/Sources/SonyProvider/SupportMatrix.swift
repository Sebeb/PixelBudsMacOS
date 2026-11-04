import Foundation
import HeadphoneCore

/// Eligibility, upstream evidence and our own status, kept apart from capability
/// descriptors. Shipped as Contents/Resources/support-matrix.json.
public struct SupportMatrix: Codable, Equatable, Sendable {
    public struct ModelRow: Codable, Equatable, Sendable {
        public var profileID: String
        public var code: String
        public var productName: String?
        public var group: String
        public var eligible: Bool
        public var topology: String
        public var upstreamFamily: String?
        public var upstreamProtocol: String?
        public var upstreamEvidence: String
        public var implementation: String
        public var hardwareVerification: String
        public var artwork: String
    }
    public struct FeatureRow: Codable, Equatable, Sendable {
        public var id: String
        public var libmdrFunction: String
        public var implementation: String
        public var notes: String?
    }
    public var schema: String
    public var extensionID: String
    public var version: String
    public var library: [String: String]
    public var protocolSelection: String
    public var capabilityDiscovery: String
    public var commandResults: String
    public var notImplemented: [String]
    public var features: [FeatureRow]
    public var models: [ModelRow]
}

extension SupportMatrix {
    public static var current: SupportMatrix {
        SupportMatrix(
            schema: "provider-support-matrix/1", extensionID: Catalog.extensionID, version: Catalog.version.description,
            library: ["libmdr": "mos9527/SonyHeadphonesClient fd8e79087a10b568f98d620a73daae1316161618 (MIT, C ABI 9)",
                      "fmt": "fmtlib/fmt 12.1.0 (MIT)",
                      "notices": "Contents/Resources/Licenses"],
            protocolSelection: "MDR V2 if the device exposes \(SonyService.v2), else V1 if it exposes \(SonyService.v1); otherwise no channel is opened",
            capabilityDiscovery: "Feature descriptors come from libmdr support-function discovery at session start; catalog rows carry none",
            commandResults: "accepted on device ACK (delivery only), confirmed only when a later device report shows the value, timedOut without ACK",
            notImplemented: ["assignable controls and any host assistant remapping", "find (no libmdr function)",
                             "paired device management, pairing mode, connection mode, multipoint source switching",
                             "playback control and volume", "listening modes, safe listening, auto power off, shutdown",
                             "BLE GATT transport", "firmware update"],
            features: [
                .init(id: CommonFeature.noiseControl, libmdrFunction: "MDR_FEATURE_NOISE_CANCELLING / AMBIENT_SOUND",
                      implementation: "experimental", notes: "V1: on/off with level 255 NC, 0 wind reduction, 1 to 20 ambient. V2: mode"),
                .init(id: Catalog.ambientLevelFeature, libmdrFunction: "MDR_FEATURE_AMBIENT_SOUND", implementation: "experimental", notes: "1 to 20, only while ambient is active"),
                .init(id: Catalog.focusOnVoiceFeature, libmdrFunction: "MDR_FEATURE_AMBIENT_SOUND", implementation: "experimental", notes: nil),
                .init(id: Catalog.adaptiveAmbientFeature, libmdrFunction: "MDR_FEATURE_ADAPTIVE_AMBIENT_SOUND", implementation: "experimental", notes: "V2 only"),
                .init(id: CommonFeature.conversationDetection, libmdrFunction: "MDR_FEATURE_SPEAK_TO_CHAT", implementation: "experimental", notes: nil),
                .init(id: CommonFeature.equalizer, libmdrFunction: "MDR_FEATURE_EQUALIZER", implementation: "experimental", notes: "presets the device advertised"),
                .init(id: Catalog.customEqualizerFeature, libmdrFunction: "MDR_FEATURE_EQUALIZER", implementation: "experimental", notes: "5 bands -10 to 10 or 10 bands -6 to 6"),
                .init(id: Catalog.clearBassFeature, libmdrFunction: "MDR_FEATURE_EQUALIZER", implementation: "experimental", notes: "5-band devices only"),
                .init(id: Catalog.dseeFeature, libmdrFunction: "MDR_FEATURE_DSEE", implementation: "experimental", notes: nil),
                .init(id: CommonFeature.wearingDetection, libmdrFunction: "MDR_FEATURE_AUTO_PAUSE", implementation: "experimental", notes: "pause when removed"),
                .init(id: Catalog.voiceGuidanceFeature, libmdrFunction: "MDR_FEATURE_VOICE_GUIDANCE", implementation: "experimental", notes: nil),
            ],
            models: Catalog.models.map { model in
                ModelRow(profileID: model.profileID, code: model.code, productName: model.productName, group: model.group,
                         eligible: true, topology: model.isHeadset ? "headset" : "earbuds with case",
                         upstreamFamily: model.upstreamFamily?.rawValue, upstreamProtocol: model.upstreamProtocol,
                         upstreamEvidence: model.upstreamEvidence,
                         implementation: "experimental, only when the device exposes an MDR V1 or V2 service",
                         hardwareVerification: "none", artwork: "generic role placeholder, no official artwork sourced")
            })
    }
}
