import Foundation
import HeadphoneCore

public enum GoogleProfiles {
    public static let id = "com.pixelbuds.google"
    public static let maestroService = "25e97ff7-24ce-4c4c-8951-f764a708f7b5"
    public static let gfpsService = "df21fe2c-2515-4fdb-8886-f12c4d67927c"
    public static let otts = id + ".ottsMode"
    public static let identity = id + ".artworkID"
    public static let bandIDs = ["lowBass", "bass", "mid", "treble", "upperTreble"]
    private static let bandSummaries = [
        "lowBass": "Changes deep bass and rumbling sounds.",
        "bass": "Changes bass and the warmth of the sound.",
        "mid": "Changes voices and the body of instruments.",
        "treble": "Changes clarity and detail in the sound.",
        "upperTreble": "Changes the highest details in the sound."
    ]
    public static let presets: [(String, String, [Double])] = [
        ("default", "Default", [0,0,0,0,0]), ("bassBoost", "Bass Boost", [4,3,1,0,0]),
        ("vocalBoost", "Vocal Boost", [-1,0,2,3,1]), ("trebleBoost", "Treble Boost", [0,0,1,3,4]),
        ("bassReduce", "Bass Reduce", [-4,-2,0,0,0])
    ]
    public static func profile(secondGeneration: Bool) -> ModelProfile {
        let modes = [NoiseModeDescriptor(id: "cancellation", name: "Noise Cancellation", category: "cancellation"),
                     .init(id: "off", name: "Off", category: "off"),
                     .init(id: "transparency", name: "Transparency", category: "transparency")]
            + (secondGeneration ? [.init(id: "adaptive", name: "Adaptive", category: "adaptive")] : [])
        let components = [("left", ComponentRole.left, "Left"), ("case", .caseUnit, "Case"), ("right", .right, "Right")].map { id, role, name in
            ComponentDescriptor(id: id, role: role, name: name,
                menuBarArtwork: .init(path: role == .caseUnit ? "PixelBudsCase.svg" : "PixelBud\(secondGeneration ? "" : "Gen1")\(name == "Left" ? "Right" : "Left").svg", isTemplate: true, accessibilityLabel: name),
                popupArtwork: .init(path: "PixelBudsPro\(secondGeneration ? "2" : "")-\(name == "Left" ? "Right" : name == "Right" ? "Left" : name).png", accessibilityLabel: name))
        }
        var features = [FeatureDescriptor(id: CommonFeature.noiseControl, name: "Noise Control", verification: .verified, access: .readWrite, editor: .choice,
                                         choices: modes.map { .init(id: $0.id, name: $0.name) }, noiseModes: modes),
            .init(id: CommonFeature.noiseCycle, name: "Hold cycle", verification: .verified, access: .readWrite, editor: .multipleChoice,
                  choices: modes.map { .init(id: $0.id, name: $0.name) }, minimumSelections: 2, requiresFeatures: [CommonFeature.touchControls, CommonFeature.gestures]),
            .init(id: CommonFeature.gestures, name: "Hold gesture", verification: .verified, access: .readWrite, editor: .assignments,
                  gestures: ["left", "right"].map { .init(id: $0, name: $0.capitalized, componentID: $0,
                      actions: [.init(id: "noiseControl", name: "Noise Control"), .init(id: "assistant", name: "Assistant")]) }, requiresFeatures: [CommonFeature.touchControls]),
            .init(id: CommonFeature.equalizer, name: "Equalizer", verification: .verified, access: .readWrite, editor: .equalizer,
                  choices: presets.map { .init(id: $0.0, name: $0.1) },
                  eqBands: zip(bandIDs, ["Low Bass", "Bass", "Mid", "Treble", "Upper Treble"]).map {
                      .init(id: $0.0, name: $0.1, gain: .init(minimum: -6, maximum: 6, step: 0.1, unit: "dB"), summary: bandSummaries[$0.0]) }),
            .init(id: CommonFeature.balance, name: "Balance", verification: .verified, access: .readWrite, editor: .number,
                  range: .init(minimum: -100, maximum: 100, step: 1)),
            .init(id: CommonFeature.find, name: "Find", verification: .verified, access: .writeOnly, editor: .action, componentIDs: ["left", "right"]),
            .init(id: otts, name: "Touch sensitivity", verification: .experimental, access: .readOnly, editor: .toggle),
            .init(id: identity, name: "Artwork identity", verification: .verified, access: .readOnly, editor: .text)]
        for (id, name) in [(CommonFeature.conversationDetection, "Conversation Detection"), (CommonFeature.wearingDetection, "In-ear Detection"),
            (CommonFeature.multipoint, "Multipoint"), (CommonFeature.touchControls, "Touch Controls"), (CommonFeature.mono, "Mono Audio"),
            (CommonFeature.volumeEQ, "Volume EQ"), (CommonFeature.hearingNotifications, "Hearing Notifications")] {
            features.append(.init(id: id, name: name, verification: .verified, access: .readWrite, editor: .toggle))
        }
        features = features.map { feature in
            var feature = feature
            if feature.id == CommonFeature.conversationDetection {
                feature.summary = "Pause media and switch to Transparency when you speak."
            } else if feature.id == CommonFeature.gestures {
                feature.summary = "Choose what touch and hold does on each earbud."
            } else if feature.id == CommonFeature.noiseCycle {
                feature.summary = "Choose which noise modes touch and hold cycles through."
            } else {
                feature.summary = CommonFeatureDescriptions.summary(for: feature)
            }
            return feature
        }
        return ModelProfile(id: id + (secondGeneration ? ".pro2" : ".pro"), manufacturer: "Google",
            name: secondGeneration ? "Pixel Buds Pro 2" : "Pixel Buds Pro", verification: .verified,
            components: components, features: features,
            menuBarArtwork: .init(path: "BudsTemplate.png", isTemplate: true, accessibilityLabel: "Pixel Buds"),
            popupArtwork: components[1].popupArtwork,
            artworkVariants: GoogleArtwork.records.filter { $0.modelID == id + (secondGeneration ? ".pro2" : ".pro") }.map(\.variant))
    }
    public static let manifest = ExtensionManifest(id: id, publisherID: "com.kshmlg", name: "Google", version: .init(1,0,1),
        transportServices: [maestroService, gfpsService], executable: "GoogleExtension",
        models: [profile(secondGeneration: false), profile(secondGeneration: true)],
        matchingRules: [.init(modelID: id + ".pro", manufacturerID: "00e0", productID: "3004"),
                        .init(modelID: id + ".pro2", manufacturerID: "00e0", productID: "3005")])
}
