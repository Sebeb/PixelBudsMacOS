import Foundation
import HeadphoneCore
import ExtensionProtocol
import CMDR

/// What the device advertised through libmdr's support-function discovery. Feature
/// descriptors are built from this, never from the model name.
struct Discovery: Equatable {
    var family: MDRFamily
    var noiseCancelling = false
    var ambient = false
    var adaptiveAmbient = false
    var speakToChat = false
    var equalizer = false
    var presets: [MDREqualizerPreset] = []
    var presetNames: [String] = []
    var bandCount = 0
    var dsee = false
    var autoPause = false
    var voiceGuidance = false
    var batterySingle = false
    var batteryLeftRight = false
    var batteryCase = false
    var wearingStatus = false

    init(family: MDRFamily) { self.family = family }

    init(_ device: MDRDevice) {
        family = device.family
        noiseCancelling = device.available(SonyFeatureNoiseCancelling)
        ambient = device.available(SonyFeatureAmbientSound)
        adaptiveAmbient = device.available(SonyFeatureAdaptiveAmbient)
        speakToChat = device.available(SonyFeatureSpeakToChat)
        equalizer = device.available(SonyFeatureEqualizer)
        if equalizer {
            presets = device.equalizerPresets().filter { $0 != SonyEqualizerUnknown }
            presetNames = presets.indices.map { device.text(SonyTextEqualizerPresetName, index: UInt32($0)) ?? "" }
            bandCount = device.equalizerBands(SonyPropertyCurrent).count
        }
        dsee = device.available(SonyFeatureDSEE)
        autoPause = device.available(SonyFeatureAutoPause)
        voiceGuidance = device.available(SonyFeatureVoiceGuidance)
        batterySingle = device.available(SonyFeatureBatterySingle)
        batteryLeftRight = device.available(SonyFeatureBatteryLeftRight)
        batteryCase = device.available(SonyFeatureBatteryCase)
        wearingStatus = device.available(SonyFeatureWearingStatus)
    }

    /// Topology from the advertised battery functions.
    var components: [ComponentDescriptor]? { components(model: nil) }

    func components(model: SonyModel?) -> [ComponentDescriptor]? {
        if batteryLeftRight { return Catalog.components(headset: false, caseBattery: batteryCase, model: model) }
        if batterySingle { return Catalog.components(headset: true, model: model) }
        return nil
    }

    var bandFrequencies: [Double?] {
        switch bandCount {
        case 5: [400, 1000, 2500, 6300, 16000]
        case 10: [31, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
        default: Array(repeating: nil, count: bandCount)
        }
    }
    /// libmdr: five bands accept -10...10, ten accept -6...6.
    var bandLimit: Double { bandCount == 10 ? 6 : 10 }
    var clearBass: Bool { bandCount == 5 }

    var noiseModes: [NoiseModeDescriptor] {
        guard noiseCancelling || ambient else { return [] }
        var modes = [NoiseModeDescriptor(id: "off", name: "Off", category: "off")]
        if noiseCancelling { modes.append(.init(id: "noiseCancelling", name: "Noise cancelling", category: "cancellation")) }
        // V1 carries wind noise reduction as ambient level 0 of the same switch.
        if family == .v1, noiseCancelling, ambient {
            modes.append(.init(id: "windNoiseReduction", name: "Wind noise reduction", category: "cancellation"))
        }
        if ambient { modes.append(.init(id: "ambient", name: "Ambient sound", category: "transparency")) }
        return modes
    }

    /// Every descriptor is experimental: available through libmdr, unverified by us.
    var features: [FeatureDescriptor] {
        var list: [FeatureDescriptor] = []
        let modes = noiseModes
        if !modes.isEmpty {
            list.append(.init(id: CommonFeature.noiseControl, name: "Noise control", verification: .experimental,
                              access: .readWrite, editor: .choice, choices: modes.map { .init(id: $0.id, name: $0.name) },
                              noiseModes: modes))
        }
        if ambient {
            list.append(.init(id: Catalog.ambientLevelFeature, name: "Ambient sound level", verification: .experimental,
                              access: .readWrite, editor: .number, range: .init(minimum: 1, maximum: 20, step: 1),
                              requiresFeatures: [CommonFeature.noiseControl]))
            list.append(.init(id: Catalog.focusOnVoiceFeature, name: "Focus on voice", verification: .experimental,
                              access: .readWrite, editor: .toggle, requiresFeatures: [CommonFeature.noiseControl]))
        }
        if ambient, adaptiveAmbient, family == .v2 {
            list.append(.init(id: Catalog.adaptiveAmbientFeature, name: "Adaptive ambient sound", verification: .experimental,
                              access: .readWrite, editor: .toggle, requiresFeatures: [CommonFeature.noiseControl]))
        }
        if speakToChat {
            list.append(.init(id: CommonFeature.conversationDetection, name: "Speak-to-Chat", verification: .experimental,
                              access: .readWrite, editor: .toggle))
        }
        if equalizer, !presets.isEmpty {
            list.append(.init(id: CommonFeature.equalizer, name: "Equalizer", verification: .experimental, access: .readWrite,
                              editor: .equalizer, choices: presets.enumerated().map { index, preset in
                                  .init(id: Self.presetID(preset), name: presetNames[index].isEmpty ? Self.presetName(preset) : presetNames[index])
                              }, section: .audio, groupID: CommonFeature.equalizer))
        } else if equalizer {
            // No advertised preset list: show the reported preset, but never offer guessed choices.
            list.append(.init(id: CommonFeature.equalizer, name: "Equalizer", verification: .experimental, access: .readOnly,
                              editor: .equalizer, choices: Self.presetNames.keys.sorted().map { .init(id: Self.presetID($0), name: Self.presetName($0)) }, section: .audio, groupID: CommonFeature.equalizer))
        }
        if equalizer, bandCount > 0 {
            let gain = NumericRange(minimum: -bandLimit, maximum: bandLimit, step: 1, unit: "step")
            list.append(.init(id: Catalog.customEqualizerFeature, name: "Custom equalizer", verification: .experimental,
                              access: .readWrite, editor: .equalizer,
                              eqBands: bandFrequencies.enumerated().map { index, frequency in
                                  .init(id: "band\(index + 1)", name: frequency.map(Self.bandName) ?? "Band \(index + 1)",
                                        frequencyHz: frequency, gain: gain,
                                        summary: frequency.map { "Adjust the level of sounds around \(Self.bandName($0))." })
                              }, section: .audio, groupID: CommonFeature.equalizer))
        }
        if equalizer, clearBass {
            list.append(.init(id: Catalog.clearBassFeature, name: "Clear Bass", verification: .experimental, access: .readWrite,
                              editor: .number, range: .init(minimum: -10, maximum: 10, step: 1),
                              section: .audio, groupID: CommonFeature.equalizer))
        }
        if dsee {
            list.append(.init(id: Catalog.dseeFeature, name: "DSEE", verification: .experimental, access: .readWrite, editor: .toggle, section: .audio))
        }
        if autoPause {
            list.append(.init(id: CommonFeature.wearingDetection, name: "Pause when removed", verification: .experimental,
                              access: .readWrite, editor: .toggle))
        }
        if voiceGuidance {
            list.append(.init(id: Catalog.voiceGuidanceFeature, name: "Voice guidance", verification: .experimental,
                              access: .readWrite, editor: .toggle))
        }
        return list.map { feature in
            var feature = feature
            switch feature.id {
            case Catalog.ambientLevelFeature: feature.summary = "Adjust how loudly you hear surrounding sounds."
            case Catalog.focusOnVoiceFeature: feature.summary = "Emphasize voices while reducing other surrounding sounds."
            case Catalog.adaptiveAmbientFeature: feature.summary = "Adjust surrounding sound levels automatically as noise changes."
            case CommonFeature.conversationDetection: feature.summary = "Quiet your music and let surrounding sound in when you speak."
            case Catalog.customEqualizerFeature: feature.summary = "Adjust the balance of bass, mids and treble."
            case Catalog.clearBassFeature: feature.summary = "Increase or reduce the bass in your audio."
            case Catalog.dseeFeature: feature.summary = "Add detail to compressed music."
            case Catalog.voiceGuidanceFeature: feature.summary = "Play spoken announcements from your headphones."
            default: feature.summary = CommonFeatureDescriptions.summary(for: feature)
            }
            return feature
        }
    }

    static func bandName(_ hz: Double) -> String { hz >= 1000 ? "\(String(format: "%g", hz / 1000)) kHz" : "\(Int(hz)) Hz" }

    /// Preset names follow libmdr's MDR_EQ_* identifiers; the device's own name wins when sent.
    static let presetNames: [UInt32: (String, String)] = [
        0: ("off", "Off"), 1: ("rock", "Rock"), 2: ("pop", "Pop"), 3: ("jazz", "Jazz"), 4: ("dance", "Dance"),
        5: ("edm", "EDM"), 6: ("rnbHipHop", "R&B/Hip-Hop"), 7: ("acoustic", "Acoustic"), 8: ("bright", "Bright"),
        9: ("excited", "Excited"), 10: ("mellow", "Mellow"), 11: ("relaxed", "Relaxed"), 12: ("vocal", "Vocal"),
        13: ("treble", "Treble"), 14: ("bass", "Bass"), 15: ("speech", "Speech"), 16: ("heavy", "Heavy"),
        17: ("clear", "Clear"), 18: ("hard", "Hard"), 19: ("soft", "Soft"), 20: ("gaming", "Gaming"),
        21: ("fps1", "FPS 1"), 22: ("fps2", "FPS 2"), 23: ("fps3", "FPS 3"), 24: ("custom", "Custom"),
        25: ("user1", "User 1"), 26: ("user2", "User 2"), 27: ("user3", "User 3"), 28: ("user4", "User 4"), 29: ("user5", "User 5"),
    ]
    static func presetID(_ preset: MDREqualizerPreset) -> String { presetNames[preset]?.0 ?? "preset\(preset)" }
    static func presetName(_ preset: MDREqualizerPreset) -> String { presetNames[preset]?.1 ?? "Preset \(preset)" }
    static func preset(id: String) -> MDREqualizerPreset? {
        if let match = presetNames.first(where: { $0.value.0 == id }) { return match.key }
        return id.hasPrefix("preset") ? UInt32(id.dropFirst(6)) : nil
    }
}

/// Reads neutral values from one libmdr property view.
enum Values {
    static func noiseChoice(_ noise: MDRNoiseControl, family: MDRFamily) -> String {
        if noise.mode == SonyNoiseOff { return "off" }
        if family == .v1 {
            if noise.ambient_level == SonyNoiseV1CancellingLevel { return "noiseCancelling" }
            return noise.ambient_level == 0 ? "windNoiseReduction" : "ambient"
        }
        return noise.mode == SonyNoiseCancelling ? "noiseCancelling" : "ambient"
    }

    static func ambientLevel(_ noise: MDRNoiseControl, family: MDRFamily) -> Double? {
        guard noiseChoice(noise, family: family) == "ambient" else { return nil }
        return Double(noise.ambient_level)
    }

    static func feature(_ id: String, device: MDRDevice, view: UInt32) -> FeatureValue? {
        let family = device.family
        switch id {
        case CommonFeature.noiseControl:
            return device.noiseControl(view).map { .choice(noiseChoice($0, family: family)) }
        case Catalog.ambientLevelFeature:
            return device.noiseControl(view).flatMap { ambientLevel($0, family: family) }.map(FeatureValue.number)
        case Catalog.focusOnVoiceFeature:
            return device.noiseControl(view).map { .boolean($0.focus_on_voice == SonyTrue) }
        case Catalog.adaptiveAmbientFeature:
            return device.noiseControl(view).map { .boolean($0.adaptive_ambient == SonyTrue) }
        case CommonFeature.conversationDetection:
            return device.speakToChat(view).map { .boolean($0.enabled == SonyTrue) }
        case CommonFeature.equalizer:
            return device.equalizer(view).map { .choice(Discovery.presetID($0.preset)) }
        case Catalog.customEqualizerFeature:
            let bands = device.equalizerBands(view)
            guard !bands.isEmpty else { return nil }
            return .equalizer(Dictionary(uniqueKeysWithValues: bands.enumerated().map { ("band\($0.offset + 1)", Double($0.element)) }))
        case Catalog.clearBassFeature:
            return device.equalizer(view).map { .number(Double($0.clear_bass)) }
        case Catalog.dseeFeature:
            return device.equalizer(view).map { .boolean($0.dsee_enabled == SonyTrue) }
        case CommonFeature.wearingDetection:
            return device.power(view).map { .boolean($0.auto_pause == SonyTrue) }
        case Catalog.voiceGuidanceFeature:
            return device.voiceGuidance(view).map { .boolean($0.enabled == SonyTrue) }
        default:
            return nil
        }
    }

    /// Stages one neutral write through libmdr. Nothing is sent until the session commits.
    static func stage(_ id: String, _ value: FeatureValue, device: MDRDevice, discovery: Discovery) -> String? {
        let family = device.family
        do {
            switch (id, value) {
            case (CommonFeature.noiseControl, .choice(let choice)):
                guard discovery.noiseModes.contains(where: { $0.id == choice }), var noise = device.noiseControl(SonyPropertyDesired) else {
                    return "Unsupported noise control mode \(choice)"
                }
                switch (family, choice) {
                case (_, "off"): noise.mode = MDRNoiseMode(SonyNoiseOff)
                case (.v1, "noiseCancelling"): noise.mode = MDRNoiseMode(SonyNoiseV1On); noise.ambient_level = UInt32(SonyNoiseV1CancellingLevel)
                case (.v1, "windNoiseReduction"): noise.mode = MDRNoiseMode(SonyNoiseV1On); noise.ambient_level = 0
                case (.v1, "ambient"):
                    noise.mode = MDRNoiseMode(SonyNoiseV1On)
                    if noise.ambient_level == 0 || noise.ambient_level == SonyNoiseV1CancellingLevel { noise.ambient_level = 20 }
                case (.v2, "noiseCancelling"): noise.mode = MDRNoiseMode(SonyNoiseCancelling)
                case (.v2, "ambient"):
                    noise.mode = MDRNoiseMode(SonyNoiseAmbient)
                    if noise.ambient_level == 0 { noise.ambient_level = 20 }
                default: return "Unsupported noise control mode \(choice)"
                }
                noise.changing_asm_level = MDRBoolean(SonyFalse)
                try device.setNoiseControl(noise)
            case (Catalog.ambientLevelFeature, .number(let level)):
                guard discovery.ambient, var noise = device.noiseControl(SonyPropertyDesired) else { return "Ambient sound is not available" }
                guard level == level.rounded(), (1...20).contains(level) else { return "Ambient level must be 1 to 20" }
                guard noiseChoice(noise, family: family) == "ambient" else { return "Switch to ambient sound first" }
                noise.ambient_level = UInt32(level)
                noise.changing_asm_level = MDRBoolean(SonyFalse)
                try device.setNoiseControl(noise)
            case (Catalog.focusOnVoiceFeature, .boolean(let on)):
                guard discovery.ambient, var noise = device.noiseControl(SonyPropertyDesired) else { return "Ambient sound is not available" }
                guard noiseChoice(noise, family: family) == "ambient" else { return "Switch to ambient sound first" }
                noise.focus_on_voice = MDRBoolean(on ? SonyTrue : SonyFalse)
                try device.setNoiseControl(noise)
            case (Catalog.adaptiveAmbientFeature, .boolean(let on)):
                guard discovery.adaptiveAmbient, var noise = device.noiseControl(SonyPropertyDesired) else { return "Adaptive ambient is not available" }
                noise.adaptive_ambient = MDRBoolean(on ? SonyTrue : SonyFalse)
                try device.setNoiseControl(noise)
            case (CommonFeature.conversationDetection, .boolean(let on)):
                guard discovery.speakToChat, var stc = device.speakToChat(SonyPropertyDesired) else { return "Speak-to-Chat is not available" }
                stc.enabled = MDRBoolean(on ? SonyTrue : SonyFalse)
                try device.setSpeakToChat(stc)
            case (CommonFeature.equalizer, .choice(let id)):
                guard let preset = Discovery.preset(id: id), discovery.presets.contains(preset) else { return "Preset \(id) is not offered by this device" }
                try device.setEqualizerPreset(preset)
            case (Catalog.customEqualizerFeature, .equalizer(let gains)):
                var bands = device.equalizerBands(SonyPropertyDesired)
                guard !bands.isEmpty else { return "Custom equalizer is not available" }
                for (key, gain) in gains {
                    guard key.hasPrefix("band"), let index = Int(key.dropFirst(4)), (1...bands.count).contains(index),
                          gain == gain.rounded(), abs(gain) <= discovery.bandLimit else { return "Invalid band \(key) = \(gain)" }
                    bands[index - 1] = Int32(gain)
                }
                try device.setEqualizerBands(bands)
            case (Catalog.clearBassFeature, .number(let level)):
                guard discovery.clearBass, level == level.rounded(), (-10...10).contains(level) else { return "Clear Bass must be -10 to 10" }
                try device.setClearBass(Int32(level))
            case (Catalog.dseeFeature, .boolean(let on)):
                guard discovery.dsee else { return "DSEE is not available" }
                try device.setDSEE(on)
            case (CommonFeature.wearingDetection, .boolean(let on)):
                guard discovery.autoPause, var power = device.power(SonyPropertyDesired) else { return "Pause when removed is not available" }
                power.auto_pause = MDRBoolean(on ? SonyTrue : SonyFalse)
                // Never stage a shutdown as a side effect of copying the power struct.
                power.shutdown_requested = MDRBoolean(SonyFalse)
                try device.setPower(power)
            case (Catalog.voiceGuidanceFeature, .boolean(let on)):
                guard discovery.voiceGuidance, var guidance = device.voiceGuidance(SonyPropertyDesired) else { return "Voice guidance is not available" }
                guidance.enabled = MDRBoolean(on ? SonyTrue : SonyFalse)
                try device.setVoiceGuidance(guidance)
            default:
                return "Unsupported feature or value for \(id)"
            }
        } catch {
            return "libmdr refused the value: \(error)"
        }
        return nil
    }
}
