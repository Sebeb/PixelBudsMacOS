import Foundation

/// Requests this extension is willing to send. Anything that touches firmware, debug modes,
/// factory state, pairing or resets is deliberately absent.
public enum Command: Equatable, Sendable {
    case noiseMode(NoiseMode)
    case ambient(Bool)
    case noiseReduction(Bool)
    case ambientLevel(Int)
    /// nil turns the equalizer off.
    case equalizer(EqualizerPreset?)
    case touchControls(enabled: Bool, current: TouchLock?)
    case findStart
    case findStop

    public var messageID: UInt8 {
        switch self {
        case .noiseMode: MessageID.noiseControls
        case .ambient: MessageID.setAmbientMode
        case .noiseReduction: MessageID.setNoiseReduction
        case .ambientLevel: MessageID.ambientVolume
        case .equalizer: MessageID.equalizer
        case .touchControls: MessageID.lockTouchpad
        case .findStart: MessageID.findMyEarbudsStart
        case .findStop: MessageID.findMyEarbudsStop
        }
    }

    /// The single byte an acknowledgement should echo when the message is in
    /// `Acknowledgement.echoesValue`.
    public var echoedValue: UInt8? { Acknowledgement.echoesValue.contains(messageID) ? payload(for: nil).first : nil }

    public func payload(for capabilities: Capabilities?) -> [UInt8] {
        switch self {
        case .noiseMode(let mode): return [mode.rawValue]
        case .ambient(let on), .noiseReduction(let on): return [on ? 1 : 0]
        case .ambientLevel(let level): return [UInt8(clamping: level)]
        case .equalizer(let preset): return [preset.map { $0.rawValue + 1 } ?? 0]
        case .touchControls(let enabled, let current):
            if case .advanced(let raw)? = current {
                // Preserve the per-gesture bits the buds reported; only the master lock changes.
                var bytes: [UInt8] = [enabled ? 1 : 0, raw >> 3 & 1, raw >> 2 & 1, raw >> 1 & 1, raw & 1]
                if capabilities?.advancedTouchLockForCalls == true { bytes += [raw >> 4 & 1, raw >> 5 & 1] }
                return bytes
            }
            return [enabled ? 0 : 1]
        case .findStart, .findStop: return []
        }
    }

    public func frame(framing: Framing, capabilities: Capabilities?) -> [UInt8] {
        FrameCodec.encode(Message(id: messageID, payload: payload(for: capabilities)), framing: framing)
    }
}
