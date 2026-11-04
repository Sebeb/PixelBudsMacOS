import Foundation
import Darwin
import HeadphoneCore

/// Symmetric request transport. A single reader and writer preserve frame order.
public actor PipePeer {
    public typealias Handler = @Sendable (WireEnvelope) async throws -> Data
    public nonisolated let events: AsyncThrowingStream<WireEnvelope, Error>
    private let eventSink: AsyncThrowingStream<WireEnvelope, Error>.Continuation
    public let instanceID: UUID
    private let input: FileHandle
    private let output: FileHandle
    private let io: PipeIO
    private let writer = DispatchQueue(label: "extension.ipc.writer")
    private var pending: [UUID: CheckedContinuation<WireEnvelope, Error>] = [:]
    private var deadlines: [UUID: Task<Void, Never>] = [:]
    private var incoming: [UUID: Task<Void, Never>] = [:]
    private var incomingDeadlines: [UUID: Task<Void, Never>] = [:]
    private var activeContext: SessionContext?
    private var revisions: [String: UInt64] = [:]
    private var handler: Handler?
    private var closed = false
    private var started = false
    private var queuedWrites = 0
    private var closedWaiters: [CheckedContinuation<Void, Never>] = []
    private let onClose: @Sendable () -> Void
    public init(input: FileHandle, output: FileHandle, instanceID: UUID, onClose: @escaping @Sendable () -> Void = {}) {
        self.input = input; self.output = output; self.instanceID = instanceID; self.onClose = onClose
        self.io = PipeIO(input: input.fileDescriptor, output: output.fileDescriptor)
        var sink: AsyncThrowingStream<WireEnvelope, Error>.Continuation!
        self.events = AsyncThrowingStream(bufferingPolicy: .bufferingOldest(128)) { sink = $0 }
        self.eventSink = sink
    }
    deinit {
        io.stop()
        if !started { io.finishReading() }
        let io = self.io
        writer.async { io.finishWriting() }
    }
    public func start(handler: Handler? = nil) {
        guard !started, !closed else { return }
        started = true; self.handler = handler
        let io = self.io
        DispatchQueue(label: "extension.ipc.reader").async { [weak self] in
            defer { io.finishReading() }
            var decoder = FrameDecoder()
            do {
                while true {
                    guard let bytes = try io.read() else { break }
                    let messages = try decoder.append(bytes)
                    // Wait for actor intake to bound the reader's queued memory.
                    let semaphore = DispatchSemaphore(value: 0)
                    Task { [weak self] in
                        for message in messages { await self?.receive(message) }
                        semaphore.signal()
                    }
                    semaphore.wait()
                }
                let error: IPCError = decoder.hasPartialFrame ? .malformedFrame : .closed
                Task { [weak self] in await self?.close(error) }
            } catch { Task { [weak self] in await self?.close(error) } }
        }
    }
    public func setSession(_ context: SessionContext?, preservingRequest: UUID? = nil) {
        activeContext = context; revisions.removeAll()
        for id in Array(pending.keys) { cancel(id, error: IPCError.staleSession) }
        for (id, task) in incoming where id != preservingRequest {
            task.cancel(); incoming.removeValue(forKey: id)
            incomingDeadlines.removeValue(forKey: id)?.cancel()
        }
    }
    public func request<T: Encodable & Sendable, R: Decodable & Sendable>(
        _ method: String, payload: T, context: SessionContext? = nil,
        timeout: TimeInterval = 10, response: R.Type
    ) async throws -> R {
        guard !closed else { throw IPCError.closed }
        guard pending.count < 128 else { throw IPCError.overloaded }
        if let context, context != activeContext { throw IPCError.staleSession }
        let id = UUID()
        let message = WireEnvelope(instanceID: instanceID, context: context, id: id, kind: .request,
                                   method: method, deadline: Date().addingTimeInterval(timeout),
                                   payload: try JSONEncoder().encode(payload))
        let reply = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                deadlines[id] = Task { [weak self] in
                    do { try await Task.sleep(nanoseconds: UInt64(max(0, min(timeout, 86400)) * 1_000_000_000)) }
                    catch { return }
                    await self?.cancel(id, error: IPCError.timedOut)
                }
                enqueue(message)
            }
        } onCancel: { Task { await self.cancel(id, error: CancellationError()) } }
        return try reply.decode(R.self)
    }
    public func sendEvent<T: Encodable & Sendable>(_ method: String, payload: T, context: SessionContext,
                                                  revision: UInt64) throws {
        guard !closed else { throw IPCError.closed }
        guard context == activeContext else { throw IPCError.staleSession }
        enqueue(WireEnvelope(instanceID: instanceID, context: context, kind: .event, method: method,
                             revision: revision, payload: try JSONEncoder().encode(payload)))
    }
    public func waitUntilClosed() async {
        if closed { return }
        await withCheckedContinuation { closedWaiters.append($0) }
    }
    public func close(_ error: Error = IPCError.closed) {
        guard !closed else { return }
        closed = true
        io.stop()
        let io = self.io
        if !started { io.finishReading() }
        writer.async { io.finishWriting() }
        try? input.close(); try? output.close()
        for id in Array(pending.keys) { finish(id, result: .failure(error)) }
        for task in incoming.values { task.cancel() }
        incoming.removeAll()
        for task in incomingDeadlines.values { task.cancel() }
        incomingDeadlines.removeAll(); eventSink.finish(throwing: error)
        for waiter in closedWaiters { waiter.resume() }
        closedWaiters.removeAll(); onClose()
    }
    private func enqueue(_ message: WireEnvelope) {
        guard !closed else { return }
        guard queuedWrites < 128 else { close(IPCError.overloaded); return }
        do {
            let frame = try FrameDecoder.encode(message)
            queuedWrites += 1
            let io = self.io
            writer.async { [weak self] in
                do {
                    try io.write(frame)
                    Task { [weak self] in await self?.didWrite() }
                }
                catch { Task { [weak self] in await self?.close(error) } }
            }
        } catch { close(error) }
    }
    private func didWrite() { queuedWrites -= 1 }
    private func finish(_ id: UUID, result: Result<WireEnvelope, Error>) {
        deadlines.removeValue(forKey: id)?.cancel()
        pending.removeValue(forKey: id)?.resume(with: result)
    }
    private func cancel(_ id: UUID, error: Error) {
        guard pending[id] != nil else { return }
        enqueue(WireEnvelope(instanceID: instanceID, id: id, kind: .cancel, method: "cancel"))
        finish(id, result: .failure(error))
    }
    private func receive(_ message: WireEnvelope) {
        guard !closed else { return }
        guard message.version == 1, message.instanceID == instanceID else { close(IPCError.incompatible); return }
        if let context = message.context, context != activeContext {
            if message.kind == .request { reply(message, result: .failure(IPCError.staleSession)) }
            return
        }
        switch message.kind {
        case .response:
            if let error = message.error {
                let failure: Error
                switch message.errorCode {
                case "transportUnderrun": failure = IPCError.transportUnderrun
                case "timedOut": failure = IPCError.timedOut
                case "staleSession": failure = IPCError.staleSession
                case "cancelled": failure = CancellationError()
                case "incompatible": failure = IPCError.incompatible
                case "overloaded": failure = IPCError.overloaded
                default: failure = IPCError.remote(error)
                }
                finish(message.id, result: .failure(failure))
            } else { finish(message.id, result: .success(message)) }
        case .cancel:
            incoming.removeValue(forKey: message.id)?.cancel()
            incomingDeadlines.removeValue(forKey: message.id)?.cancel()
        case .event:
            guard let revision = message.revision, message.context != nil else { close(IPCError.malformedFrame); return }
            // Byte chunks are an ordered stream per channel, not replaceable state.
            // Concurrent channels can arrive with interleaved global revisions.
            if message.method != WireMethod.transportBytes && message.method != WireMethod.transportLost {
                if let previous = revisions[message.method], revision <= previous { return }
                revisions[message.method] = revision
            }
            if case .dropped = eventSink.yield(message) { close(IPCError.overloaded) }
        case .request:
            guard incoming.count < 128, incoming[message.id] == nil else { close(IPCError.overloaded); return }
            guard let handler else { reply(message, result: .failure(IPCError.remote("Unknown method"))); return }
            if let deadline = message.deadline, deadline <= Date() { reply(message, result: .failure(IPCError.timedOut)); return }
            let remaining = message.deadline?.timeIntervalSinceNow ?? 10
            incomingDeadlines[message.id] = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: UInt64(max(0, min(remaining, 86400)) * 1_000_000_000)) }
                catch { return }
                await self?.expireIncoming(message)
            }
            incoming[message.id] = Task { [weak self] in
                let result: Result<Data, Error>
                do { result = .success(try await handler(message)) } catch { result = .failure(error) }
                guard !Task.isCancelled else { return }
                await self?.completeIncoming(message, result: result)
            }
        }
    }
    private func expireIncoming(_ message: WireEnvelope) {
        guard let task = incoming.removeValue(forKey: message.id) else { return }
        task.cancel(); incomingDeadlines.removeValue(forKey: message.id)
        if !closed, message.context == nil || message.context == activeContext {
            reply(message, result: .failure(IPCError.timedOut))
        }
    }
    private func completeIncoming(_ message: WireEnvelope, result: Result<Data, Error>) {
        incoming.removeValue(forKey: message.id)
        incomingDeadlines.removeValue(forKey: message.id)?.cancel()
        guard !closed, message.context == nil || message.context == activeContext else { return }
        reply(message, result: result)
    }
    private func reply(_ request: WireEnvelope, result: Result<Data, Error>) {
        var message = WireEnvelope(instanceID: instanceID, context: request.context, id: request.id,
                                   kind: .response, method: request.method)
        switch result {
        case .success(let data): message.payload = data
        case .failure(let error):
            message.error = String(describing: error)
            if error is CancellationError { message.errorCode = "cancelled" }
            else if let error = error as? IPCError {
                switch error {
                case .transportUnderrun: message.errorCode = "transportUnderrun"
                case .timedOut: message.errorCode = "timedOut"
                case .staleSession: message.errorCode = "staleSession"
                case .incompatible: message.errorCode = "incompatible"
                case .overloaded: message.errorCode = "overloaded"
                default: break
                }
            }
        }
        enqueue(message)
    }
}

/// Each queue owns its duplicated descriptor until its work ends. Closing the public
/// handles cannot invalidate a read or let the OS reuse its descriptor underneath it.
private final class PipeIO: @unchecked Sendable {
    private let reader: Int32
    private let writer: Int32
    private let lock = NSLock()
    private var stopped = false
    private var readerFinished = false
    private var writerFinished = false
    init(input: Int32, output: Int32) {
        reader = dup(input); writer = dup(output)
        _ = fcntl(writer, F_SETNOSIGPIPE, 1)
        _ = fcntl(writer, F_SETFL, fcntl(writer, F_GETFL) | O_NONBLOCK)
    }
    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func stop() { lock.lock(); stopped = true; lock.unlock() }
    func finishReading() {
        lock.lock(); defer { lock.unlock() }
        guard !readerFinished else { return }
        readerFinished = true; Darwin.close(reader)
    }
    func finishWriting() {
        lock.lock(); defer { lock.unlock() }
        guard !writerFinished else { return }
        writerFinished = true; Darwin.close(writer)
    }
    func read() throws -> Data? {
        while !isStopped {
            var descriptor = pollfd(fd: reader, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 100)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { throw IPCError.closed }
            var storage = [UInt8](repeating: 0, count: 65536)
            let count = Darwin.read(reader, &storage, storage.count)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw IPCError.closed }
            if count == 0 { return nil }
            return Data(storage.prefix(count))
        }
        return nil
    }
    func write(_ data: Data) throws {
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                guard !isStopped else { throw IPCError.closed }
                var descriptor = pollfd(fd: writer, events: Int16(POLLOUT), revents: 0)
                let ready = poll(&descriptor, 1, 100)
                if ready == 0 || (ready < 0 && errno == EINTR) { continue }
                guard ready > 0 else { throw IPCError.closed }
                let count = Darwin.write(writer, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                guard count > 0 else { throw IPCError.closed }
                offset += count
            }
        }
    }
}
