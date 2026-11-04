import HeadphoneCore

/// A canonical update cancels the whole gesture, including later drag events.
struct EqualizerGesture {
    private(set) var draft: [String: Double]?
    private var activeBand: String?
    private var startingGain = 0.0
    private var startingGains: [String: Double] = [:]
    private var cancelled = false

    mutating func move(band: EQBandDescriptor, gains: [String: Double], translation: Double, height: Double, span: Double) {
        guard !cancelled else { return }
        if activeBand == nil {
            activeBand = band.id
            startingGain = gains[band.id] ?? 0
            startingGains = gains
            draft = gains
        }
        guard activeBand == band.id else { return }
        draft?[band.id] = EqualizerGeometry.snapped(startingGain - translation / height * span, range: band.gain)
    }

    mutating func finish(bandID: String) -> [String: Double]? {
        defer { self = EqualizerGesture() }
        guard activeBand == bandID, !cancelled, let draft, draft != startingGains else { return nil }
        return draft
    }

    mutating func cancel() {
        if activeBand != nil { cancelled = true }
        draft = nil
        activeBand = nil
    }
}
