import Foundation
import OSLog

/// RFCOMM is a byte stream: a callback can contain partial or multiple frames.
struct GFPSFrame: Equatable {
    let group: UInt8
    let code: UInt8
    let payload: Data

    var encoded: Data {
        Data([group, code, UInt8(payload.count >> 8), UInt8(payload.count & 0xff)]) + payload
    }
}

struct GFPSFrameDecoder {
    private var buffer = Data()

    mutating func append(_ data: Data) -> [GFPSFrame] {
        buffer.append(data)
        var frames: [GFPSFrame] = []
        while buffer.count >= 4 {
            let bytes = [UInt8](buffer.prefix(4))
            let size = Int(bytes[2]) << 8 | Int(bytes[3])
            guard buffer.count >= size + 4 else { break }
            frames.append(GFPSFrame(group: bytes[0], code: bytes[1], payload: Data(buffer.dropFirst(4).prefix(size))))
            buffer = Data(buffer.dropFirst(size + 4))
        }
        return frames
    }
}

/// Only device-reported state drives the bell. A successful RFCOMM write alone
/// says nothing about whether the buds accepted an action.
actor GFPSRinging {
    private static let log = Logger(subsystem: "com.kshmlg.PixelBudsBar", category: "ringing")
    enum Failure: Error, Equatable, CustomStringConvertible {
        case closed, busy, unacknowledged, rejected(UInt8)
        var description: String {
            switch self {
            case .closed: return "Ringing connection closed"
            case .busy: return "Another ring command is pending"
            case .unacknowledged: return "Buds did not acknowledge the ring command"
            case .rejected(let reason): return "Buds rejected the ring command (reason \(reason))"
            }
        }
    }

    nonisolated let states: AsyncStream<UInt8?>
    private let stateContinuation: AsyncStream<UInt8?>.Continuation
    private let send: (Data) async throws -> Void
    private var decoder = GFPSFrameDecoder()
    private var pending: (id: UUID, target: UInt8, revision: UInt64, continuation: CheckedContinuation<Void, Error>)?
    private var acknowledgementTimeout: Task<Void, Never>?
    private var ringTimeout: Task<Void, Never>?
    private var closed = false
    private var reportRevision: UInt64 = 0
    private let acknowledgementDuration: Duration
    static let ringSeconds: UInt8 = 60

    init(acknowledgementDuration: Duration = .seconds(1), send: @escaping (Data) async throws -> Void) {
        let stream = AsyncStream<UInt8?>.makeStream()
        states = stream.stream
        stateContinuation = stream.continuation
        self.send = send
        self.acknowledgementDuration = acknowledgementDuration
    }

    func ring(_ target: UInt8) async throws {
        guard !closed else { throw Failure.closed }
        guard pending == nil else { throw Failure.busy }
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                pending = (id, target, reportRevision, continuation)
                Task {
                    do {
                        // The explicit timeout bounds ringing even if the app exits.
                        let payload = target == 0 ? Data([0]) : Data([target, Self.ringSeconds])
                        try await send(GFPSFrame(group: 4, code: 1, payload: payload).encoded)
                        armAcknowledgementTimeout(id)
                    } catch {
                        failPending(id, error: error)
                    }
                }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func armAcknowledgementTimeout(_ id: UUID) {
        guard pending?.id == id else { return }
        acknowledgementTimeout = Task {
            do { try await Task.sleep(for: acknowledgementDuration) } catch { return }
            // ACKs have no transaction ID. Retire this channel after a timeout
            // so a late ACK cannot be mistaken for a later command's response.
            close(error: Failure.unacknowledged)
        }
    }

    private func cancel(_ id: UUID) {
        guard pending?.id == id else { return }
        close(error: CancellationError())
    }

    private func failPending(_ id: UUID, error: Error) {
        guard pending?.id == id else { return }
        close(error: error)
    }

    func receive(_ data: Data) async {
        guard !closed else { return }
        for frame in decoder.append(data) {
            let bytes = [UInt8](frame.payload)
            if (frame.group == 4 && frame.code == 1) || (frame.group == 0xff && bytes.prefix(2) == [4, 1]) || (frame.group == 0xff && bytes.dropFirst().prefix(2) == [4, 1]) {
                Self.log.debug("Received ring frame: \(frame.encoded.map { String(format: "%02x", $0) }.joined(separator: " "), privacy: .public)")
            }
            if frame.group == 4, frame.code == 1, let state = bytes.first, state <= 3 {
                publish(state, seconds: bytes.count > 1 ? bytes[1] : nil)
                // Remote gestures and other Seekers can change the current state.
                try? await send(GFPSFrame(group: 0xff, code: 1, payload: Data([4, 1]) + frame.payload).encoded)
            } else if frame.group == 0xff, frame.code == 1, bytes.count >= 2,
                      bytes[0] == 4, bytes[1] == 1 {
                if bytes.count >= 3, bytes[2] <= 3 {
                    let seconds = bytes.count >= 4 ? bytes[3] : (pending?.target == bytes[2] ? Self.ringSeconds : nil)
                    publish(bytes[2], seconds: seconds)
                } else if bytes.count == 2, let pending, pending.revision == reportRevision {
                    // A bare ACK confirms acceptance of our requested action.
                    // Preserve a newer remote report if it arrived first.
                    publish(pending.target, seconds: pending.target == 0 ? nil : Self.ringSeconds)
                }
                finishPending(.success(()))
            } else if frame.group == 0xff, frame.code == 2, bytes.count >= 3,
                      bytes[1] == 4, bytes[2] == 1 {
                if bytes.count >= 4, bytes[3] <= 3 {
                    publish(bytes[3], seconds: bytes.count >= 5 ? bytes[4] : nil)
                }
                finishPending(.failure(Failure.rejected(bytes[0])))
            }
        }
    }

    private func publish(_ state: UInt8, seconds: UInt8?) {
        reportRevision += 1
        ringTimeout?.cancel()
        stateContinuation.yield(state)
        if state != 0, let seconds, seconds > 0 {
            ringTimeout = Task {
                do { try await Task.sleep(for: .seconds(Int(seconds))) } catch { return }
                stateContinuation.yield(0)
            }
        }
    }

    private func finishPending(_ result: Result<Void, Error>) {
        acknowledgementTimeout?.cancel()
        acknowledgementTimeout = nil
        let continuation = pending?.continuation
        pending = nil
        continuation?.resume(with: result)
    }

    func close(error: Error = Failure.closed) {
        guard !closed else { return }
        closed = true
        ringTimeout?.cancel()
        finishPending(.failure(error))
        stateContinuation.yield(nil)
        stateContinuation.finish()
    }
}
