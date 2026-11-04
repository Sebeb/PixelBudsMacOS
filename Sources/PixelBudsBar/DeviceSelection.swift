import Foundation

struct PairedBuds: Identifiable, Equatable {
    let id: String
    let name: String
    let model: BudsConnection.Model
    let connected: Bool
}

/// A generation distinguishes A/B/A from work still running for the first A.
struct DeviceSelection {
    static let defaultsKey = "pixelBudsBar.selectedDeviceAddress"
    private(set) var deviceID: String?
    private(set) var generation = UUID()
    /// Commands waiting for this choice must survive recovery of its connection.
    private(set) var choiceToken = UUID()

    init(devices: [PairedBuds], savedID: String?) {
        deviceID = devices.first { $0.id == savedID }?.id
            ?? devices.first { $0.connected }?.id ?? devices.first?.id
    }

    mutating func select(_ id: String?) {
        guard id != deviceID else { return }
        deviceID = id
        choiceToken = UUID()
        invalidate()
    }

    mutating func invalidate() { generation = UUID() }
    func accepts(_ token: UUID) -> Bool { generation == token }
    func acceptsChoice(_ token: UUID) -> Bool { choiceToken == token }
}

/// Ending an older refresh must not release a newer refresh's ownership.
struct PopoverRefreshOwnership {
    private(set) var owner: UUID?

    mutating func begin() -> UUID? {
        guard owner == nil else { return nil }
        let token = UUID()
        owner = token
        return token
    }

    mutating func finish(_ token: UUID) {
        if owner == token { owner = nil }
    }

    mutating func reset() { owner = nil }
}
