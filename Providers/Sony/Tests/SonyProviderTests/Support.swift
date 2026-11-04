import Foundation
import HeadphoneCore
import ExtensionProtocol

/// MDR framing as documented in libmdr's Command.cpp: 0x3E, escaped body, 0x3C. The body is
/// type, sequence, 4-byte big-endian length, payload and an 8-bit additive checksum.
/// Test-only: production framing is entirely libmdr's.
enum MDRFrame {
    static let ack: UInt8 = 0x01, data: UInt8 = 0x0C, dataNo2: UInt8 = 0x0E

    static func pack(type: UInt8, seq: UInt8, payload: [UInt8]) -> [UInt8] {
        let n = UInt32(payload.count)
        var body: [UInt8] = [type, seq, UInt8(n >> 24), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)] + payload
        body.append(body.reduce(0, &+))
        var frame: [UInt8] = [0x3E]
        for byte in body {
            if [0x3C, 0x3D, 0x3E].contains(byte) { frame += [0x3D, byte & 0xEF] } else { frame.append(byte) }
        }
        frame.append(0x3C)
        return frame
    }

    /// Splits a byte stream into (type, seq, payload) frames.
    static func unpack(_ stream: [UInt8]) -> [(type: UInt8, seq: UInt8, payload: [UInt8])] {
        var frames: [(UInt8, UInt8, [UInt8])] = []
        var body: [UInt8] = [], inside = false, escape = false
        for byte in stream {
            if !inside { inside = byte == 0x3E; body = []; continue }
            if byte == 0x3C {
                inside = false
                if body.count >= 7 { frames.append((body[0], body[1], Array(body[6..<(body.count - 1)]))) }
                continue
            }
            if escape { body.append(byte | 0x10); escape = false } else if byte == 0x3D { escape = true } else { body.append(byte) }
        }
        return frames
    }
}

/// Device-side RX packets recorded by the SonyHeadphonesClient maintainers (MIT) and fetched
/// with libmdr by Scripts/bootstrap-libmdr.sh. These are upstream hardware captures, not
/// captures made by this project.
enum Capture {
    static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".vendor/src/SonyHeadphonesClient/tests")
    }
    static func rx(_ name: String) throws -> [[UInt8]] {
        let directory = root.appendingPathComponent(name)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".bin") && $0.contains("-rx.") }.sorted()
        return try files.map { [UInt8](try Data(contentsOf: directory.appendingPathComponent($0))) }
    }
}

/// Plays a recorded device over the brokered channel and acknowledges later writes.
final class FakeSony: HostTransportBroker, @unchecked Sendable {
    let lock = NSLock()
    var peer: PipePeer?
    var opened: [String] = []
    var written: [UInt8] = []
    var closed = 0
    var replay: [[UInt8]] = []
    /// Called for each host DATA frame once the replay is consumed; returns device frames.
    var respond: ((_ type: UInt8, _ seq: UInt8, _ payload: [UInt8]) -> [[UInt8]])?
    var revision: UInt64 = 0
    /// Holds device replies back, to model a slow acknowledgement.
    var replyDelay: TimeInterval = 0
    var channel = UUID()
    var context: SessionContext?
    var deviceSeq: UInt8 = 0

    func open(_ request: TransportOpen, context: SessionContext) async throws -> TransportChannel {
        let (channel, stream): (UUID, [UInt8]) = lock.withLock {
            opened.append(request.serviceID); self.channel = UUID(); self.context = context
            deviceSeq = replay.compactMap { MDRFrame.unpack($0).first }.last { $0.type != MDRFrame.ack }.map { 1 - $0.seq } ?? 0
            return (self.channel, replay.flatMap { $0 })
        }
        // Coalesced 500-byte chunks: frames are split across events and several share one.
        Task {
            var offset = 0
            while offset < stream.count {
                let end = min(offset + 500, stream.count)
                await self.send(Array(stream[offset..<end]))
                offset = end
            }
        }
        return TransportChannel(id: channel)
    }

    func write(_ request: TransportBytes, context: SessionContext) async throws {
        let bytes = [UInt8](request.bytes)
        let replies: [[UInt8]] = lock.withLock {
            written += bytes
            guard let respond else { return [] }
            return MDRFrame.unpack(bytes).filter { $0.type != MDRFrame.ack }.flatMap { respond($0.type, $0.seq, $0.payload) }
        }
        let delay = lock.withLock { replyDelay }
        Task {
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
            for reply in replies { await self.send(reply) }
        }
    }

    func close(_ channel: TransportChannel, context: SessionContext) async { lock.withLock { closed += 1 } }
    func closeSession(_ context: SessionContext) async {}

    func nextDeviceSeq() -> UInt8 { defer { deviceSeq = 1 - deviceSeq }; return deviceSeq }

    func send(_ bytes: [UInt8]) async {
        let (peer, revision, channel, context) = lock.withLock { self.revision += 1; return (self.peer, self.revision, self.channel, self.context) }
        guard let context else { return }
        try? await peer?.sendEvent(WireMethod.transportBytes, payload: TransportBytes(channelID: channel, bytes: Data(bytes)),
                                   context: context, revision: revision)
    }

    func lose() async {
        let (peer, revision, channel, context) = lock.withLock { self.revision += 1; return (self.peer, self.revision, self.channel, self.context) }
        guard let context else { return }
        try? await peer?.sendEvent(WireMethod.transportLost, payload: TransportChannel(id: channel), context: context, revision: revision)
    }
}
