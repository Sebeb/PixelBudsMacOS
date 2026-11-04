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

    func hidesContent(autohide: StatusAutohideMode, hasLowBattery: Bool, now: TimeInterval) -> Bool {
        autohide != .off && !hasLowBattery && revealUntil.map { now < $0 } != true
    }

    func mode(preferred: StatusBatteryMode, autohide: StatusAutohideMode, hasLowBattery: Bool, now: TimeInterval) -> StatusBatteryMode {
        hidesContent(autohide: autohide, hasLowBattery: hasLowBattery, now: now) ? .hidden : preferred
    }

    func showsDeviceIcons(autohide: StatusAutohideMode, hasLowBattery: Bool, now: TimeInterval) -> Bool {
        autohide != .batteryAndDeviceIcons || !hidesContent(autohide: autohide, hasLowBattery: hasLowBattery, now: now)
    }
}
