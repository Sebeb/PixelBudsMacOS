import Foundation
import HeadphoneCore
import ExtensionProtocol
import ManufacturerSDK
import GalaxyBudsProtocol

public enum ProviderError: Error, Equatable, CustomStringConvertible {
    case unknownProfile(String)
    case serviceNotExposed(String)
    case unsupportedModel(String)
    case transportLost

    public var description: String {
        switch self {
        case .unknownProfile(let id): "Unknown model profile \(id)"
        case .serviceNotExposed(let uuid): "Device does not expose service \(uuid); no channel was opened"
        case .unsupportedModel(let name): "\(name) is outside this extension's supported scope"
        case .transportLost: "Bluetooth channel closed"
        }
    }
}

/// Owns the single `peer.events` consumer and fans transport events out to the session
/// that owns the channel.
public actor GalaxyBudsProvider: ManufacturerProvider {
    private var session: Session?
    private var pump: Task<Void, Never>?
    let firstStatusTimeout: TimeInterval
    let commandTimeout: TimeInterval

    public init(firstStatusTimeout: TimeInterval = 4, commandTimeout: TimeInterval = 3) {
        self.firstStatusTimeout = firstStatusTimeout; self.commandTimeout = commandTimeout
    }

    public func open(_ request: OpenSession, client: ExtensionClient) async throws -> DeviceSnapshot {
        if let session { await session.shutdown(closeTransport: true); self.session = nil }
        let start = try SessionStart(request)
        startPump(client.peer)
        let session = Session(start: start, client: client, commandTimeout: commandTimeout)
        self.session = session
        do {
            return try await session.open(firstStatusTimeout: firstStatusTimeout)
        } catch {
            await session.shutdown(closeTransport: true)
            if self.session === session { self.session = nil }
            throw error
        }
    }

    public func command(_ operation: DeviceOperation, context: SessionContext) async throws -> CommandResult {
        guard let session, session.context == context else { throw IPCError.staleSession }
        return await session.command(operation)
    }

    public func close(_ context: SessionContext) async {
        guard let session, session.context == context else { return }
        self.session = nil
        await session.shutdown(closeTransport: true)
    }

    private func startPump(_ peer: PipePeer) {
        guard pump == nil else { return }
        pump = Task { [weak self] in
            do {
                for try await event in peer.events {
                    await self?.route(event)
                }
            } catch {}
            await self?.peerEnded()
        }
    }

    private func route(_ event: WireEnvelope) async {
        guard let session, event.context == session.context else { return }
        switch event.method {
        case WireMethod.transportBytes:
            guard let bytes = try? event.decode(TransportBytes.self) else { return }
            await session.receive(bytes)
        case WireMethod.transportLost:
            guard let channel = try? event.decode(TransportChannel.self) else { return }
            await session.lost(channel)
        default: break
        }
    }

    private func peerEnded() async {
        if let session { await session.shutdown(closeTransport: false) }
        session = nil
    }
}

/// What can be decided from the open request alone, before any channel exists.
struct SessionStart {
    let request: OpenSession
    let profileModel: GalaxyModel?
    let familyID: String?
    let serviceID: String
    let framing: Framing

    init(_ request: OpenSession) throws {
        self.request = request
        let exposed = Set(request.device.serviceIDs.map { $0.lowercased() })
        if let model = Catalog.model(forProfileID: request.modelID), model.isInScope {
            profileModel = model; familyID = nil; serviceID = model.serviceUUID; framing = model.framing
        } else if request.modelID == Catalog.sppNewFamilyID {
            profileModel = nil; familyID = request.modelID; serviceID = ServiceUUID.sppNew; framing = .standard
        } else if request.modelID == Catalog.standardFamilyID {
            profileModel = nil; familyID = request.modelID; serviceID = ServiceUUID.standardSPP; framing = .standard
        } else {
            throw ProviderError.unknownProfile(request.modelID)
        }
        // Never open a guessed channel: the device's own service list must include it.
        guard exposed.contains(serviceID) else { throw ProviderError.serviceNotExposed(serviceID) }
    }
}

actor Session {
    nonisolated let context: SessionContext
    private let start: SessionStart
    private let client: ExtensionClient
    private let commandTimeout: TimeInterval
    private var decoder: StreamDecoder
    private var channel: TransportChannel?
    private var model: GalaxyModel?
    private var profile: ModelProfile
    private var status: Status?
    private var revision: UInt64 = 0
    private var statusRevision: UInt64 = 0
    private var observedAt: Date?
    /// Message IDs that have had a command end without its acknowledgement. A late ACK for
    /// one of them cannot be told apart from the next command's, so for the rest of the
    /// session their ACKs never settle a command; only a fresh status report can.
    private var unattributableAcks: Set<UInt8> = []
    private var failure: String?
    private var firstStatusWaiters: [CheckedContinuation<Void, Never>] = []
    private var pending: PendingCommand?
    private var opened = false
    /// Bytes can be routed before the transport.open reply has been applied here.
    private var earlyBytes: [TransportBytes] = []

    init(start: SessionStart, client: ExtensionClient, commandTimeout: TimeInterval) {
        self.start = start; self.client = client; self.context = start.request.context
        self.commandTimeout = commandTimeout
        decoder = StreamDecoder(framing: start.framing)
        model = start.profileModel
        profile = start.profileModel.map { Catalog.profile($0) } ?? Catalog.familyProfile(id: start.familyID!)
    }

    func open(firstStatusTimeout: TimeInterval) async throws -> DeviceSnapshot {
        channel = try await client.openTransport(serviceID: start.serviceID)
        let early = earlyBytes; earlyBytes.removeAll()
        for bytes in early { await receive(bytes) }
        // Galaxy Buds push EXTENDED_STATUS_UPDATED on connect; no request is sent for it.
        if status == nil, failure == nil {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await self.waitForFirstStatus() }
                group.addTask { try? await Task.sleep(nanoseconds: UInt64(firstStatusTimeout * 1e9)); await self.releaseFirstStatusWaiters() }
                await group.next(); group.cancelAll()
            }
            releaseFirstStatusWaiters()
        }
        if let failure { throw ProviderError.unsupportedModel(failure) }
        opened = true
        return snapshot()
    }

    private func waitForFirstStatus() async {
        if status != nil || failure != nil { return }
        await withCheckedContinuation { firstStatusWaiters.append($0) }
    }

    private func releaseFirstStatusWaiters() {
        let waiters = firstStatusWaiters; firstStatusWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    func receive(_ bytes: TransportBytes) async {
        if channel == nil, !opened, failure == nil, earlyBytes.count < 64 { earlyBytes.append(bytes); return }
        guard bytes.channelID == channel?.id, failure == nil else { return }
        for output in decoder.append([UInt8](bytes.bytes)) {
            guard case .message(let message) = output, !message.isFragment else { continue }
            await handle(message)
        }
    }

    func lost(_ lost: TransportChannel) async {
        guard lost.id == channel?.id else { return }
        channel = nil
        if let pending {
            pending.finish(.init(status: .cancelled, message: ProviderError.transportLost.description))
            relinquish(pending)
        }
        await publishStatus(.init(state: .failed, reason: ProviderError.transportLost.description))
    }

    func shutdown(closeTransport: Bool) async {
        if let pending { pending.finish(.init(status: .cancelled, message: "Session closed")); relinquish(pending) }
        releaseFirstStatusWaiters()
        if closeTransport, let channel { try? await client.closeTransport(channel) }
        channel = nil
    }

    private func handle(_ message: Message) async {
        switch message.id {
        case MessageID.extendedStatusUpdated: await extendedStatus(message.payload)
        case MessageID.statusUpdated:
            guard let model, let current = status,
                  let update = try? StatusDecoder.status(message.payload, model: model, revision: current.revision) else { return }
            var merged = current
            merged.left = update.left; merged.right = update.right
            merged.caseBattery = update.caseBattery ?? current.caseBattery
            apply(merged)
        case MessageID.noiseControlsUpdate:
            guard var current = status, let first = message.payload.first, let mode = NoiseMode(rawValue: first),
                  model.map({ Capabilities(model: $0, revision: current.revision).noiseControl == .modes }) == true else { return }
            current.noiseMode = mode; apply(current)
        case MessageID.ambientModeUpdated:
            guard var current = status, let first = message.payload.first, model == .budsPlus else { return }
            current.ambientEnabled = first == 1; apply(current)
        case MessageID.acknowledgement:
            if let ack = Acknowledgement(message) { pending?.acknowledged(ack) }
            if let pending, pending.done { relinquish(pending) }
            return
        case MessageID.findMyEarbudsStop:
            // The buds stopped ringing; nothing about ringing was ever claimed, so no state changes.
            return
        default: return
        }
        await publish()
    }

    private func extendedStatus(_ payload: [UInt8]) async {
        do {
            if model == nil {
                let ids = try StatusDecoder.deviceIDs(extendedStatus: payload)
                let identified = GalaxyModel(deviceID: ids.right) ?? GalaxyModel(deviceID: ids.left)
                if let identified, !identified.isInScope {
                    failure = Catalog.name(identified)
                    releaseFirstStatusWaiters()
                    await publishStatus(.init(state: .failed, reason: ProviderError.unsupportedModel(failure!).description))
                    if let channel { try? await client.closeTransport(channel) }
                    channel = nil
                    return
                }
                // Only a family whose framing and service agree with the report is refined.
                if let identified, identified.serviceUUID == start.serviceID {
                    model = identified
                    profile = Catalog.profile(identified)
                }
            }
            if let model {
                let decoded = try StatusDecoder.extendedStatus(payload, model: model)
                let reported = [decoded.deviceIDRight, decoded.deviceIDLeft].compactMap { $0 }.compactMap(GalaxyModel.init(deviceID:))
                if !reported.isEmpty, !reported.contains(model) {
                    // The matched profile disagrees with the buds: fall back rather than pretend.
                    self.model = nil
                    profile = Catalog.familyProfile(id: start.serviceID == ServiceUUID.sppNew ? Catalog.sppNewFamilyID : Catalog.standardFamilyID)
                    apply(try StatusDecoder.commonPrefix(extendedStatus: payload))
                } else {
                    profile = Catalog.profile(model, revision: decoded.revision)
                    apply(decoded)
                }
            } else if start.framing == .standard {
                apply(try StatusDecoder.commonPrefix(extendedStatus: payload))
            }
        } catch {
            // A truncated report leaves the previous state in place.
        }
        releaseFirstStatusWaiters()
    }

    private func apply(_ new: Status) {
        status = new; observedAt = Date()
        pending?.observed(new)
        // Settled by a report, perhaps before its ACK: retire it in this same turn, before any
        // newer command can start and read the message ID as trustworthy.
        if let pending, pending.done { relinquish(pending) }
    }

    // MARK: Commands

    func command(_ operation: DeviceOperation) async -> CommandResult {
        guard let channel else { return .init(status: .rejected, message: ProviderError.transportLost.description) }
        guard let model else { return .init(status: .rejected, message: "Model not confirmed by the device") }
        let capabilities = Capabilities(model: model, revision: status?.revision ?? 0)
        let command: Command
        switch Mapping.command(for: operation, capabilities: capabilities, status: status) {
        case .failure(let error): return .init(status: .rejected, message: error.reason)
        case .success(let value): command = value
        }
        let frame = command.frame(framing: model.framing, capabilities: capabilities)
        if let previous = pending { previous.finish(.init(status: .superseded)); relinquish(previous) }
        let waiter = PendingCommand(command: command, expectation: Mapping.expectation(for: operation),
                                    trustAcknowledgements: !unattributableAcks.contains(command.messageID))
        pending = waiter
        do { try await client.write(channelID: channel.id, bytes: Data(frame)) }
        catch {
            // The bytes may have reached the buds before the broker failed or was cancelled,
            // so a late ACK is possible and the message ID is retired like a timeout.
            let cancelled = Task.isCancelled || error is CancellationError
            waiter.finish(.init(status: cancelled ? .cancelled : .rejected,
                                message: "Write did not complete (\(error)); the buds may still have received it"))
            relinquish(waiter)
            return await waiter.result()
        }
        let timeout = commandTimeout
        await withTaskGroup(of: Void.self) { group in
            group.addTask { _ = await waiter.result() }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9)) }
            await group.next()
            // A no-op when device evidence already settled it; otherwise releases the waiter.
            waiter.finish(Task.isCancelled ? .init(status: .cancelled, message: "Cancelled after sending; the buds may have applied it")
                                           : waiter.timeoutResult())
            group.cancelAll()
        }
        relinquish(waiter)
        return await waiter.result()
    }

    /// The only way a command stops being pending. Retiring and clearing happen in one actor
    /// turn, and a newer pending command is never cleared by an older one finishing.
    private func relinquish(_ waiter: PendingCommand) {
        // A command that ended without its own acknowledgement may still receive it later.
        if !waiter.receivedAcknowledgement { unattributableAcks.insert(waiter.command.messageID) }
        if pending === waiter { pending = nil }
    }

    // MARK: Snapshot

    private func snapshot() -> DeviceSnapshot {
        revision += 1
        return Mapping.snapshot(context: context, profile: profile, model: model, status: status,
                                observedAt: observedAt, revision: revision)
    }

    private func publish() async {
        guard opened else { return }
        try? await client.publish(snapshot())
    }

    private func publishStatus(_ status: SessionStatus) async {
        statusRevision += 1
        try? await client.publishStatus(status, revision: statusRevision)
    }
}

/// One in-flight write and the device evidence that settles it.
final class PendingCommand: @unchecked Sendable {
    let command: Command
    let expectation: (Status) -> Bool?
    let trustAcknowledgements: Bool
    private let lock = NSLock()
    private var continuation: CheckedContinuation<CommandResult, Never>?
    private var settled: CommandResult?
    private var acknowledged = false
    private var unattributedAcknowledgement = false

    init(command: Command, expectation: @escaping (Status) -> Bool?, trustAcknowledgements: Bool) {
        self.command = command; self.expectation = expectation; self.trustAcknowledgements = trustAcknowledgements
    }

    /// True only for an acknowledgement attributable to this command.
    var receivedAcknowledgement: Bool { lock.lock(); defer { lock.unlock() }; return acknowledged }

    var done: Bool { lock.lock(); defer { lock.unlock() }; return settled != nil }

    func result() async -> CommandResult {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let settled { lock.unlock(); continuation.resume(returning: settled); return }
            self.continuation = continuation
            lock.unlock()
        }
    }

    func finish(_ result: CommandResult) {
        lock.lock()
        guard settled == nil else { lock.unlock(); return }
        settled = result
        let continuation = self.continuation; self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: result)
    }

    func acknowledged(_ ack: Acknowledgement) {
        guard ack.messageID == command.messageID else { return }
        guard trustAcknowledgements else {
            lock.lock(); unattributedAcknowledgement = true; lock.unlock()
            return
        }
        lock.lock(); acknowledged = true; lock.unlock()
        if let echoed = command.echoedValue, let reported = ack.parameters.first {
            finish(reported == echoed ? .init(status: .confirmed, message: "Device acknowledged the applied value")
                                      : .init(status: .rejected, message: "Device acknowledged a different value (\(reported))"))
        } else if case .findStart = command {
            finish(.init(status: .accepted, message: "Device acknowledged; ringing cannot be observed"))
        } else if case .findStop = command {
            finish(.init(status: .accepted, message: "Device acknowledged"))
        }
    }

    func observed(_ status: Status) {
        if expectation(status) == true { finish(.init(status: .confirmed, message: "Device reported the new value")) }
    }

    func timeoutResult() -> CommandResult {
        lock.lock(); defer { lock.unlock() }
        if acknowledged { return .init(status: .accepted, message: "Device acknowledged without reporting the value") }
        if unattributedAcknowledgement {
            return .init(status: .accepted, message: "Sent; an acknowledgement arrived but may belong to an earlier request")
        }
        switch command {
        // Find has no documented acknowledgement; the bytes were delivered but nothing confirms ringing.
        case .findStart, .findStop: return .init(status: .accepted, message: "Sent; the device does not confirm ringing")
        default: return .init(status: .timedOut, message: "No acknowledgement from the device")
        }
    }
}
