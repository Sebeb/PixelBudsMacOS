import Foundation

public enum Placement: UInt8, Sendable {
    case disconnected = 0, wearing = 1, idle = 2, inCase = 3, closedCase = 4
}

public enum DecodeError: Error, Equatable, Sendable {
    case truncated(messageID: UInt8, needed: Int, actual: Int)
}

public struct BudState: Equatable, Sendable {
    public var battery: Int?
    public var placement: Placement?
    public var charging: Bool?
    public init(battery: Int? = nil, placement: Placement? = nil, charging: Bool? = nil) {
        self.battery = battery; self.placement = placement; self.charging = charging
    }
}

public enum TouchLock: Equatable, Sendable {
    /// Buds Pro and older, or Buds2 before revision 4: one locked flag.
    case simple(locked: Bool)
    /// Buds2 revision 4 onward: an unlocked flag in bit 7 plus per-gesture bits.
    case advanced(raw: UInt8)

    public var touchEnabled: Bool {
        switch self {
        case .simple(let locked): !locked
        case .advanced(let raw): raw & 0x80 != 0
        }
    }
}

/// The fields of EXTENDED_STATUS_UPDATED (97) and STATUS_UPDATED (96) this extension uses.
public struct Status: Equatable, Sendable {
    public var revision: Int
    public var left: BudState
    public var right: BudState
    public var caseBattery: Int?
    public var noiseMode: NoiseMode?
    public var ambientEnabled: Bool?
    public var ancEnabled: Bool?
    public var ambientLevel: Int?
    /// 0 means the equalizer is off; n means preset n - 1.
    public var equalizerMode: Int?
    public var touchLock: TouchLock?
    public var deviceIDLeft: UInt16?
    public var deviceIDRight: UInt16?
}

private struct Reader {
    let id: UInt8
    let bytes: [UInt8]
    func byte(_ index: Int) throws -> UInt8 {
        guard index < bytes.count else { throw DecodeError.truncated(messageID: id, needed: index + 1, actual: bytes.count) }
        return bytes[index]
    }
    func optionalByte(_ index: Int) -> UInt8? { index < bytes.count ? bytes[index] : nil }
    func uint16(_ index: Int) throws -> UInt16 { UInt16(try byte(index)) | UInt16(try byte(index + 1)) << 8 }
}

public enum StatusDecoder {
    /// Device IDs in the shared prefix of every Buds Live or newer extended status, which is
    /// what refines a service-UUID match into a concrete model before the model is known.
    public static func deviceIDs(extendedStatus payload: [UInt8]) throws -> (left: UInt16, right: UInt16) {
        let r = Reader(id: MessageID.extendedStatusUpdated, bytes: payload)
        return (try r.uint16(14), try r.uint16(16))
    }

    /// Battery and placement only, valid for any Buds+ or newer model. Used while a session is
    /// still on the generic family profile.
    public static func commonPrefix(extendedStatus payload: [UInt8]) throws -> Status {
        let r = Reader(id: MessageID.extendedStatusUpdated, bytes: payload)
        let placement = try r.byte(6)
        return Status(revision: Int(try r.byte(0)),
                      left: BudState(battery: Int(try r.byte(2)), placement: Placement(rawValue: placement >> 4)),
                      right: BudState(battery: Int(try r.byte(3)), placement: Placement(rawValue: placement & 0x0F)),
                      caseBattery: Int(try r.byte(7)))
    }

    public static func extendedStatus(_ payload: [UInt8], model: GalaxyModel) throws -> Status {
        let r = Reader(id: MessageID.extendedStatusUpdated, bytes: payload)
        let revision = Int(try r.byte(0))
        if model == .buds {
            let wear = try r.byte(6)
            return Status(revision: revision,
                          left: BudState(battery: Int(try r.byte(2)), placement: wear & 0x10 != 0 ? .wearing : nil),
                          right: BudState(battery: Int(try r.byte(3)), placement: wear & 0x01 != 0 ? .wearing : nil),
                          ambientEnabled: try r.byte(7) == 1, equalizerMode: nil)
        }
        var status = try commonPrefix(extendedStatus: payload)
        let capabilities = Capabilities(model: model, revision: revision)
        if model == .budsPlus {
            status.ambientEnabled = try r.byte(8) == 1
            status.ambientLevel = Int(try r.byte(9))
            status.equalizerMode = Int(try r.byte(11))
            status.touchLock = .simple(locked: try r.byte(12) == 1)
            status.deviceIDLeft = try r.uint16(15)
            status.deviceIDRight = try r.uint16(17)
            return status
        }
        status.equalizerMode = Int(try r.byte(9))
        let touch = try r.byte(10)
        status.touchLock = capabilities.advancedTouchLock ? .advanced(raw: touch) : .simple(locked: touch == 1)
        let noise = try r.byte(12)
        if model == .budsLive { status.ancEnabled = noise == 1 } else { status.noiseMode = NoiseMode(rawValue: noise) }
        (status.deviceIDLeft, status.deviceIDRight) = try deviceIDs(extendedStatus: payload)
        // Ambient volume moved to byte 23 from Buds Pro on; absent bytes stay unknown.
        if capabilities.ambientLevelMaximum != nil, model >= .budsPro { status.ambientLevel = r.optionalByte(23).map(Int.init) }
        return status
    }

    /// STATUS_UPDATED carries live battery, placement and, where supported, charging bits.
    public static func status(_ payload: [UInt8], model: GalaxyModel, revision: Int) throws -> Status {
        let r = Reader(id: MessageID.statusUpdated, bytes: payload)
        if model == .buds {
            let wear = try r.byte(5)
            return Status(revision: revision,
                          left: BudState(battery: Int(try r.byte(1)), placement: wear & 0x10 != 0 ? .wearing : nil),
                          right: BudState(battery: Int(try r.byte(2)), placement: wear & 0x01 != 0 ? .wearing : nil))
        }
        let placement = try r.byte(5)
        var status = Status(revision: Int(try r.byte(0)),
                            left: BudState(battery: Int(try r.byte(1)), placement: Placement(rawValue: placement >> 4)),
                            right: BudState(battery: Int(try r.byte(2)), placement: Placement(rawValue: placement & 0x0F)),
                            caseBattery: Int(try r.byte(6)))
        if Capabilities(model: model, revision: revision).chargingState {
            let charging = try r.byte(7)
            status.left.charging = charging & 0x10 != 0
            status.right.charging = charging & 0x04 != 0
        }
        return status
    }
}

/// UNIVERSAL_MSG_ID_ACKNOWLEDGEMENT (66): the acknowledged message ID followed by parameters.
public struct Acknowledgement: Equatable, Sendable {
    public var messageID: UInt8
    public var parameters: [UInt8]
    public init?(_ message: Message) {
        guard message.id == MessageID.acknowledgement, let first = message.payload.first else { return nil }
        messageID = first; parameters = Array(message.payload.dropFirst())
    }
    /// Messages whose acknowledgement echoes the applied single-byte value.
    public static let echoesValue: Set<UInt8> = [MessageID.ambientVolume, MessageID.noiseControls,
                                                 MessageID.setNoiseReduction, MessageID.equalizer]
}
