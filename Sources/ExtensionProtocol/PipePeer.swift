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
    private let writer = DispatchQueue(label: "extension.ipc.writer")
    private var pending: [UUID: CheckedContinuation<WireEnvelope, Error>] = [:]
    private var deadlines: [UUID: Task<Void, Never>] = [:]
    private var incoming: [UUID: Task<Void, Never>] = [:]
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
        _ = fcntl(output.fileDescriptor, F_SETNOSIGPIPE, 1)
        var sink: AsyncThrowingStream<WireEnvelope, Error>.Continuation!
        self.events = AsyncThrowingStream(bufferingPolicy: .bufferingOldest(128)) { sink = $0 }
        self.eventSink = sink
    }
    public func start(handler: Handler? = nil) {
        guard !started else { return }
        started = true; self.handler = handler
        let input = self.input
        DispatchQueue(label: "extension.ipc.reader").async { [weak self] in
            var decoder = FrameDecoder()
            do {
                while true {
                    var storage = [UInt8](repeating: 0, count: 65536)
                    let count = Darwin.read(input.fileDescriptor, &storage, storage.count)
                    if count < 0 {
                        if errno == EINTR { continue }
                        throw IPCError.closed
                    }
                    if count == 0 { break }
                    let bytes = Data(storage.prefix(count))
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
        for id in Array(pending.keys) { finish(id, result: .failure(IPCError.staleSession)) }
        for (id, task) in incoming where id != preservingRequest { task.cancel(); incoming.removeValue(forKey: id) }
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
        try? input.close(); try? output.close()
        for id in Array(pending.keys) { finish(id, result: .failure(error)) }
        for task in incoming.values { task.cancel() }
        incoming.removeAll(); eventSink.finish(throwing: error)
        for waiter in closedWaiters { waiter.resume() }
        closedWaiters.removeAll(); onClose()
    }
    private func enqueue(_ message: WireEnvelope) {
        guard !closed else { return }
        guard queuedWrites < 128 else { close(IPCError.overloaded); return }
        do {
            let frame = try FrameDecoder.encode(message)
            queuedWrites += 1
            let output = self.output
            writer.async { [weak self] in
                do {
                    try output.write(contentsOf: frame)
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
            finish(message.id, result: message.error.map { .failure(IPCError.remote($0)) } ?? .success(message))
        case .cancel:
            incoming.removeValue(forKey: message.id)?.cancel()
        case .event:
            guard let revision = message.revision, message.context != nil else { close(IPCError.malformedFrame); return }
            if let previous = revisions[message.method], revision <= previous { return }
            revisions[message.method] = revision
            if case .dropped = eventSink.yield(message) { close(IPCError.overloaded) }
        case .request:
            guard incoming.count < 128, incoming[message.id] == nil else { close(IPCError.overloaded); return }
            guard let handler else { reply(message, result: .failure(IPCError.remote("Unknown method"))); return }
            if let deadline = message.deadline, deadline <= Date() { reply(message, result: .failure(IPCError.timedOut)); return }
            incoming[message.id] = Task { [weak self] in
                let result: Result<Data, Error>
                do { result = .success(try await handler(message)) } catch { result = .failure(error) }
                guard !Task.isCancelled else { return }
                await self?.completeIncoming(message, result: result)
            }
        }
    }
    private func completeIncoming(_ message: WireEnvelope, result: Result<Data, Error>) {
        incoming.removeValue(forKey: message.id)
        guard !closed, message.context == nil || message.context == activeContext else { return }
        reply(message, result: result)
    }
    private func reply(_ request: WireEnvelope, result: Result<Data, Error>) {
        var message = WireEnvelope(instanceID: instanceID, context: request.context, id: request.id,
                                   kind: .response, method: request.method)
        switch result {
        case .success(let data): message.payload = data
        case .failure(let error): message.error = String(describing: error)
        }
        enqueue(message)
    }
}
