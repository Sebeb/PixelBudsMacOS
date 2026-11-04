import Foundation

/// Connection reveals use monotonic time, independently of redraws and battery updates.
struct StatusBatteryVisibility {
    static let revealDuration: TimeInterval = 30
    private var connected = false
    private var deviceID: String?
    private var availableComponents: Set<String> = []
    private(set) var revealUntil: TimeInterval?

    mutating func update(connected: Bool, deviceID: String?, components: Set<String>, now: TimeInterval) {
        if !connected {
            self.connected = false
            self.deviceID = nil
            availableComponents = []
            revealUntil = nil
            return
        }
        if !self.connected || self.deviceID != deviceID || !components.isSubset(of: availableComponents) {
            revealUntil = now + Self.revealDuration
        }
        self.connected = true
        self.deviceID = deviceID
        availableComponents = components
    }

    func mode(preferred: StatusBatteryMode, autohide: Bool, hasLowBattery: Bool, now: TimeInterval) -> StatusBatteryMode {
        guard preferred != .hidden, autohide else { return preferred }
        if hasLowBattery || revealUntil.map({ now < $0 }) == true { return preferred }
        return .hidden
    }
}
