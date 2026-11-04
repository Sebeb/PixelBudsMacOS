import Foundation

public enum ServiceUUID {
    /// Note the trailing `34fd`: this is not the Bluetooth base UUID.
    public static let legacy = "00001102-0000-1000-8000-00805f9b34fd"
    public static let standardSPP = "00001101-0000-1000-8000-00805f9b34fb"
    public static let sppNew = "2e73a4ad-332d-41fc-90e2-16bef06523f2"
}

public enum MessageID {
    public static let acknowledgement: UInt8 = 66
    public static let statusUpdated: UInt8 = 96
    public static let extendedStatusUpdated: UInt8 = 97
    public static let noiseControlsUpdate: UInt8 = 119
    public static let noiseControls: UInt8 = 120
    public static let setAmbientMode: UInt8 = 128
    public static let ambientModeUpdated: UInt8 = 129
    public static let ambientVolume: UInt8 = 132
    public static let equalizer: UInt8 = 134
    public static let lockTouchpad: UInt8 = 144
    public static let setNoiseReduction: UInt8 = 152
    public static let findMyEarbudsStart: UInt8 = 160
    public static let findMyEarbudsStop: UInt8 = 161
}

/// Ordered by release, which is what the per-field layout rules compare against.
public enum GalaxyModel: Int, CaseIterable, Codable, Sendable, Comparable {
    case buds = 1, budsPlus, budsLive, budsPro, buds2, buds2Pro, budsFE, budsCore, buds3, buds3Pro, buds3FE, buds4, buds4Pro

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Mainline scope excludes Fan Editions. Galaxy Buds Core awaits a product decision and
    /// stays out until the parent scope says otherwise.
    public var isInScope: Bool { ![.budsFE, .buds3FE, .budsCore].contains(self) }

    public var deviceIDs: [UInt16] {
        switch self {
        case .buds: [257, 14336]
        case .budsPlus: Array(258...266)
        case .budsLive: Array(278...284)
        case .budsPro: Array(298...301)
        case .buds2: Array(313...321) + [14337]
        case .buds2Pro: Array(325...328)
        case .budsFE: [330, 331]
        case .budsCore: [322, 323]
        case .buds3: [333, 334]
        case .buds3Pro: [340, 341]
        case .buds3FE: [347, 348]
        case .buds4: [355, 356]
        case .buds4Pro: Array(359...361)
        }
    }

    public init?(deviceID: UInt16) {
        guard let model = Self.allCases.first(where: { $0.deviceIDs.contains(deviceID) }) else { return nil }
        self = model
    }

    public var framing: Framing { self == .buds ? .legacy : .standard }

    public var serviceUUID: String {
        switch self {
        case .buds: ServiceUUID.legacy
        case .budsPlus, .budsLive, .budsPro: ServiceUUID.standardSPP
        default: ServiceUUID.sppNew
        }
    }
}

public enum NoiseControlKind: Equatable, Sendable {
    case none
    /// Buds+: SET_AMBIENT_MODE boolean, ambient on or off.
    case ambientToggle
    /// Buds Live: SET_NOISE_REDUCTION boolean, ANC on or off.
    case ancToggle
    /// Buds Pro onward: NOISE_CONTROLS mode byte.
    case modes
}

public enum NoiseMode: UInt8, CaseIterable, Sendable {
    case off = 0, noiseReduction = 1, ambient = 2
}

public enum EqualizerPreset: UInt8, CaseIterable, Sendable {
    case bassBoost = 0, soft, dynamic, clear, trebleBoost
}

/// Capabilities resolved from the model and the extended-status revision the buds report.
public struct Capabilities: Equatable, Sendable {
    public var model: GalaxyModel
    public var revision: Int
    public var noiseControl: NoiseControlKind
    public var ambientLevelMaximum: Int?
    public var advancedTouchLock: Bool
    public var advancedTouchLockForCalls: Bool
    public var chargingState: Bool
    public var customEqualizer: Bool
    /// Writes are only offered where the payload is documented for the model.
    public var writable: Bool
    public var find: Bool

    public init(model: GalaxyModel, revision: Int) {
        self.model = model; self.revision = revision
        func from(_ rule: Int?) -> Bool { rule.map { revision >= $0 } ?? true }
        switch model {
        case .buds: noiseControl = .none
        case .budsPlus: noiseControl = .ambientToggle
        case .budsLive: noiseControl = .ancToggle
        default: noiseControl = .modes
        }
        // Only models whose upstream spec lists a plain ambient volume. Buds2 Pro and
        // Buds3 Pro expose a different customize-ambient message instead.
        switch model {
        case .budsPlus, .buds2, .buds3, .buds4: ambientLevelMaximum = 2
        case .budsPro: ambientLevelMaximum = 3
        case .buds4Pro: ambientLevelMaximum = 4
        default: ambientLevelMaximum = nil
        }
        switch model {
        case .buds2: advancedTouchLock = from(4); advancedTouchLockForCalls = from(7); chargingState = from(10)
        case .buds2Pro, .buds3, .buds3Pro, .buds4, .buds4Pro:
            advancedTouchLock = true; advancedTouchLockForCalls = true; chargingState = true
        default: advancedTouchLock = false; advancedTouchLockForCalls = false; chargingState = false
        }
        customEqualizer = [.buds3, .buds3Pro, .buds4, .buds4Pro].contains(model)
        // The 2019 Buds use a divergent legacy layout; keep it read-only.
        writable = model != .buds && model.isInScope
        find = writable
    }
}
