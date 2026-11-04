import Foundation

/// Galaxy Buds RFCOMM frame variants. See PROTOCOL_FACTS.md for sources.
public enum Framing: String, Codable, Sendable {
    /// Galaxy Buds (2019): SOM 0xFE, one type byte, one size byte, EOM 0xEE.
    case legacy
    /// Buds+ onward: SOM 0xFD, 16-bit little-endian header, EOM 0xDD.
    case standard

    var startOfMessage: UInt8 { self == .legacy ? 0xFE : 0xFD }
    var endOfMessage: UInt8 { self == .legacy ? 0xEE : 0xDD }
    var headerSize: Int { 2 }
    /// Standard headers keep the size in their low 10 bits.
    var maximumSize: Int { self == .legacy ? 0xFF : 0x3FF }
}

public struct Message: Equatable, Sendable {
    public var id: UInt8
    public var payload: [UInt8]
    /// Standard header bit 0x1000 or the legacy type byte. Upstream encoders and decoders
    /// disagree on which value means "response", so nothing here depends on its meaning.
    public var typeFlag: Bool
    /// Standard header bit 0x2000. How fragments combine is undocumented, so they are surfaced
    /// separately and never merged into a guessed payload.
    public var isFragment: Bool
    public init(id: UInt8, payload: [UInt8] = [], typeFlag: Bool = false, isFragment: Bool = false) {
        self.id = id; self.payload = payload; self.typeFlag = typeFlag; self.isFragment = isFragment
    }
}

public enum FrameError: Error, Equatable, Sendable {
    case badStart(UInt8)
    case badEnd(UInt8)
    case badChecksum(expected: UInt16, actual: UInt16)
    case sizeOutOfRange(Int)
}

public enum CRC16 {
    /// CRC-16/XMODEM: polynomial 0x1021, initial value 0, no reflection, no final XOR.
    public static func xmodem<S: Sequence>(_ bytes: S) -> UInt16 where S.Element == UInt8 {
        var crc: UInt16 = 0
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        return crc
    }
}

public enum FrameCodec {
    public static func encode(_ message: Message, framing: Framing) -> [UInt8] {
        // Size counts the message ID and the two CRC bytes along with the payload.
        let size = message.payload.count + 3
        precondition(size <= framing.maximumSize, "payload too large for one frame")
        var frame = [framing.startOfMessage]
        switch framing {
        case .legacy:
            frame += [message.typeFlag ? 1 : 0, UInt8(size)]
        case .standard:
            var header = UInt16(size)
            if message.typeFlag { header |= 0x1000 }
            if message.isFragment { header |= 0x2000 }
            frame += [UInt8(header & 0xFF), UInt8(header >> 8)]
        }
        let body = [message.id] + message.payload
        let crc = CRC16.xmodem(body)
        frame += body
        frame += [UInt8(crc & 0xFF), UInt8(crc >> 8)]
        frame.append(framing.endOfMessage)
        return frame
    }
}

/// Reassembles frames from an RFCOMM byte stream that may split or coalesce them.
public struct StreamDecoder: Sendable {
    public enum Output: Equatable, Sendable {
        case message(Message)
        case error(FrameError)
    }
    public let framing: Framing
    private var buffer: [UInt8] = []
    /// A single corrupt frame cannot make the buffer grow without bound.
    public static let maximumBuffered = 4096
    public init(framing: Framing) { self.framing = framing }
    public var bufferedCount: Int { buffer.count }

    public mutating func append(_ bytes: [UInt8]) -> [Output] {
        buffer += bytes
        var outputs: [Output] = []
        while let first = buffer.first {
            guard first == framing.startOfMessage else {
                outputs.append(.error(.badStart(first)))
                resynchronize(dropping: 1)
                continue
            }
            guard buffer.count >= 1 + framing.headerSize else { break }
            let size: Int, typeFlag: Bool, isFragment: Bool
            switch framing {
            case .legacy:
                typeFlag = buffer[1] != 0; isFragment = false; size = Int(buffer[2])
            case .standard:
                let header = UInt16(buffer[1]) | UInt16(buffer[2]) << 8
                typeFlag = header & 0x1000 != 0; isFragment = header & 0x2000 != 0; size = Int(header & 0x3FF)
            }
            guard size >= 3 else {
                outputs.append(.error(.sizeOutOfRange(size)))
                resynchronize(dropping: 1)
                continue
            }
            let total = 1 + framing.headerSize + size + 1
            guard buffer.count >= total else { break }
            let body = Array(buffer[3..<(3 + size - 2)])
            let stored = UInt16(buffer[3 + size - 2]) | UInt16(buffer[3 + size - 1]) << 8
            let end = buffer[total - 1]
            if end != framing.endOfMessage {
                outputs.append(.error(.badEnd(end)))
                resynchronize(dropping: 1)
                continue
            }
            let computed = CRC16.xmodem(body)
            if computed != stored {
                outputs.append(.error(.badChecksum(expected: computed, actual: stored)))
                buffer.removeFirst(total)
                continue
            }
            outputs.append(.message(Message(id: body[0], payload: Array(body.dropFirst()),
                                            typeFlag: typeFlag, isFragment: isFragment)))
            buffer.removeFirst(total)
        }
        if buffer.count > Self.maximumBuffered {
            outputs.append(.error(.sizeOutOfRange(buffer.count)))
            buffer.removeAll()
        }
        return outputs
    }

    /// Skips to the next start byte so one corrupt frame does not poison the stream.
    private mutating func resynchronize(dropping count: Int) {
        buffer.removeFirst(min(count, buffer.count))
        if let next = buffer.firstIndex(of: framing.startOfMessage) { buffer.removeFirst(next) } else { buffer.removeAll() }
    }
}
