import Foundation
import MaestroIOBluetooth

/// Display-only history, scoped to a Bluetooth address. Never authorizes actions.
struct BudsDisplayState: Equatable, Codable {
    var deviceID: String
    var deviceName: String
    var model: BudsConnection.Model
    var reportedModelID: UInt32?
    var selectedArtworkID: UInt32?
    var leftBattery: Int32?
    var rightBattery: Int32?
    var caseBattery: Int32?
    private var ancRaw: Int?
    var anc: MaestroPw_AncState? { ancRaw.flatMap(MaestroPw_AncState.init(rawValue:)) }

    mutating func update(left: Int32?, right: Int32?, caseLevel: Int32?, anc: MaestroPw_AncState?) {
        if let left { leftBattery = left }
        if let right { rightBattery = right }
        if let caseLevel { caseBattery = caseLevel }
        if let anc, NoiseControlIcon.assetName(for: anc) != nil { ancRaw = anc.rawValue }
    }

    enum ComponentStatus: String {
        case disconnected = "Disconnected"
        case updating = "Updating"
        case connected = "Connected"
        case charging = "Charging"
        case chargingInCase = "Charging in case"
        case inCase = "In case"
        case inEar = "In ear"
        var label: String { rawValue }
    }

    static func status(connected: Bool, batteryKnown: Bool, charging: Bool,
                       inCase: Bool = false, inEar: Bool = false) -> ComponentStatus {
        guard connected, batteryKnown else { return .disconnected }
        if charging { return inCase ? .chargingInCase : .charging }
        if inCase { return .inCase }
        if inEar { return .inEar }
        return .connected
    }

    static let cacheKey = "pixelBudsBar.displayHistory"
    static func load(deviceID: String, defaults: UserDefaults = .standard) -> Self? {
        guard let data = defaults.data(forKey: cacheKey),
              let entries = try? JSONDecoder().decode([String: Self].self, from: data) else { return nil }
        return entries[deviceID]
    }

    func save(defaults: UserDefaults = .standard) {
        let entries = defaults.data(forKey: Self.cacheKey)
            .flatMap { try? JSONDecoder().decode([String: Self].self, from: $0) } ?? [:]
        var updated = entries
        updated[deviceID] = self
        if let data = try? JSONEncoder().encode(updated) { defaults.set(data, forKey: Self.cacheKey) }
    }
}
