/// CoreAudio exposes decoded PCM, whose sample rate does not identify the
/// over-the-air codec. Keep it unknown until an authoritative source exists.
enum CodecProbe {
    static func label(forDeviceNamed name: String) -> String? { nil }
}
