import Foundation

/// Semantic defaults also describe features from older installed extensions.
/// Provider text wins because superficially similar settings can behave differently.
public enum CommonFeatureDescriptions {
    public static func summary(for feature: FeatureDescriptor) -> String? {
        if let summary = feature.summary { return summary.isEmpty ? nil : summary }
        guard feature.access != .readOnly else { return nil }
        switch feature.id {
        case CommonFeature.noiseControl: return "Choose how much surrounding sound you hear."
        case CommonFeature.noiseCycle: return "Choose which noise modes the hold gesture cycles through."
        case CommonFeature.equalizer:
            return feature.eqBands.isEmpty ? "Choose a sound preset." : "Adjust the balance of bass, mids and treble."
        case CommonFeature.balance: return "Adjust the volume balance between left and right."
        case CommonFeature.mono: return "Play the same combined audio in both ears."
        case CommonFeature.wearingDetection: return "Pause playback when you remove your headphones."
        case CommonFeature.multipoint: return "Connect to two Bluetooth devices at the same time."
        case CommonFeature.gestures: return "Choose what each gesture does."
        case CommonFeature.find: return "Play a sound to help locate your earbuds."
        case CommonFeature.touchControls: return "Enable touch controls on your headphones."
        case CommonFeature.volumeEQ: return "Adjust bass and treble automatically as volume changes."
        case CommonFeature.hearingNotifications: return "Notify you when your listening volume stays high."
        default: return nil
        }
    }
}
