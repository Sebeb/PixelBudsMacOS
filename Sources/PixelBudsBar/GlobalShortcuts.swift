import KeyboardShortcuts

/// App-wide hotkey names. KeyboardShortcuts persists the user's chosen
/// combination under each name in UserDefaults, so adding a new shortcut is
/// purely a matter of declaring its name here and wiring the handler.
///
/// No defaults are set; the recorder UI in Settings starts blank and the
/// user opts in by picking a combination they like.
extension KeyboardShortcuts.Name {
    /// Cycles only the selected device's live advertised noise modes.
    static let cycleNoiseMode = Self("cycleNoiseMode")

    static let noiseControlOff = Self("noiseControlOff")
    static let ambientMode = Self("ambientMode")
    static let noiseCancellationOn = Self("noiseCancellationOn")

    /// Finds the selected device's supported components.
    static let ringBuds = Self("ringBuds")
}
