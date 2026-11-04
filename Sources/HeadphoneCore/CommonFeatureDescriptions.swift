import Foundation

/// Semantic defaults also describe features from older installed extensions.
/// Provider text wins because superficially similar settings can behave differently.
public enum CommonFeatureDescriptions {
    public static func summary(for feature: FeatureDescriptor) -> String? {
        if let summary = feature.summary { return summary.isEmpty ? nil : summary }
        guard feature.access != .readOnly else { return nil }
        switch feature.id {
        case CommonFeature.noiseControl: return "Choose how much surrounding sound you hear."
        case CommonFeature.noiseCycle: return "Choose which noise modes the gesture cycles through."
        case CommonFeature.equalizer:
            return feature.eqBands.isEmpty ? "Choose a sound preset." : "Change the level of different parts of the sound."
        case CommonFeature.balance: return "Adjust the volume balance between left and right."
        case CommonFeature.mono: return "Play the same combined audio in both ears."
        case CommonFeature.wearingDetection: return "Pause playback when you remove your headphones."
        case CommonFeature.multipoint: return "Connect to two Bluetooth devices at the same time."
        case CommonFeature.gestures: return "Choose what each gesture does."
        case CommonFeature.find: return "Play a sound to help find your headphones."
        case CommonFeature.touchControls: return "Enable touch controls on your headphones."
        case CommonFeature.volumeEQ: return "Adjust bass and treble automatically as volume changes."
        case CommonFeature.hearingNotifications: return "Notify you when your listening volume stays high."
        default: return nil
        }
    }

    public static func bandSummary(frequencyHz: Double?) -> String? {
        guard let frequencyHz, frequencyHz.isFinite, frequencyHz > 0 else { return nil }
        switch frequencyHz {
        case ..<250: return "Changes bass and rumbling sounds."
        case ..<2000: return "Changes the body of voices and instruments."
        case ...6000: return "Changes the clarity of voices and instruments."
        default: return "Changes high-pitched detail in the sound."
        }
    }

}
