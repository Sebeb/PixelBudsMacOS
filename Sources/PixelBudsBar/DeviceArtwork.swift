import AppKit

/// Only Google's released metadata identifies a color; Bluetooth names do not.
struct DeviceArtwork: Decodable, Identifiable, Equatable {
    let id: UInt32
    let name: String
    let variant: String
    let left: String
    let caseUnit: String
    let right: String

    enum CodingKeys: String, CodingKey {
        case id, name, variant, left, caseUnit = "case", right
    }

    var model: BudsConnection.Model {
        switch name {
        case "Pixel Buds Pro": return .gen1
        case "Pixel Buds Pro 2": return .gen2
        default: return .unknown
        }
    }

    var label: String { "\(name) · \(retailColor ?? variant)" }

    // Only verified retail names are offered for manual selection. Other released
    // IDs remain available for automatic matching to their exact original art.
    var retailColor: String? {
        switch id {
        case 7265015: return "Charcoal"
        case 10148625: return "Lemongrass"
        case 16092647: return "Coral"
        case 15860238: return "Fog"
        case 10999712: return "Porcelain"
        case 567679: return "Bay"
        case 12934265: return "Porcelain"
        case 195735: return "Hazel"
        case 16456173: return "Wintergreen"
        case 3073403: return "Peony"
        case 14298545: return "Moonstone"
        case 9616317: return "Almost Black"
        case 9895602: return "Clearly White"
        case 361213: return "Quite Mint"
        case 11341739: return "Oh So Orange"
        case 9135787: return "Dark Olive"
        case 7441431: return "Clearly White"
        case 6865449: return "Sea"
        case 4093248: return "Charcoal"
        default: return nil
        }
    }

    static let catalog: [DeviceArtwork] = {
        let url = resourceURL("DeviceArtwork", extension: "json")!
        return try! JSONDecoder().decode([DeviceArtwork].self, from: Data(contentsOf: url))
    }()

    static func find(_ id: UInt32?) -> DeviceArtwork? {
        id.flatMap { id in catalog.first { $0.id == id } }
    }

    static func resourceURL(_ name: String, extension ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.module.url(forResource: name, withExtension: ext)
    }

    static func functionalModel(reported: UInt32, fallback: BudsConnection.Model) -> BudsConnection.Model {
        find(reported)?.model ?? fallback
    }

    static func resolved(reported: UInt32?, selected: UInt32?, model: BudsConnection.Model) -> DeviceArtwork? {
        // An unknown reported ID is evidence of an unsupported variant, not
        // permission to borrow a previously selected color from another model.
        if let reported { return find(reported) }
        guard let artwork = find(selected), model == .unknown || artwork.model == model else { return nil }
        return artwork
    }

    func asset(for kind: PopupComponent.Kind) -> String {
        switch kind {
        case .left: return left
        case .caseUnit: return caseUnit
        case .right: return right
        }
    }
}

/// RFCOMM chunks need not align with Message Stream frame boundaries.
struct GFPSModelIDParser {
    private var buffer = Data()

    mutating func receive(_ chunk: Data) -> [UInt32] {
        buffer.append(chunk)
        var ids: [UInt32] = []
        while buffer.count >= 4 {
            let bytes = Array(buffer.prefix(4))
            let length = Int(bytes[2]) << 8 | Int(bytes[3])
            guard buffer.count >= length + 4 else { break }
            if bytes[0] == 0x03, bytes[1] == 0x01, length == 3 {
                let id = buffer.dropFirst(4).prefix(3).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                ids.append(id)
            }
            buffer = Data(buffer.dropFirst(length + 4))
        }
        return ids
    }
}
