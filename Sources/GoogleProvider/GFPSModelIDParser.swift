import Foundation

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
