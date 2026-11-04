import Foundation
import HeadphoneCore
import ExtensionProtocol
import ManufacturerSDK
import CMDR

public enum ProviderError: Error, Equatable, CustomStringConvertible {
    case unknownProfile(String)
    case noMDRService
    case libmdr(String)

    public var description: String {
        switch self {
        case .unknownProfile(let id): "Unknown model profile \(id)"
        case .noMDRService: "Device exposes no Sony MDR service; no channel was opened"
        case .libmdr(let detail): "libmdr: \(detail)"
        }
    }
}

public struct Timing: Sendable {
    public var initialization: TimeInterval = 8
    public var acknowledgement: TimeInterval = 5
    public var confirmation: TimeInterval = 2
    public var idlePoll: TimeInterval = 0.01
    public var batterySync: TimeInterval = 60
    public init() {}
}

/// Owns the single `peer.events` consumer and routes transport events to the session.
public actor SonyHeadphonesProvider: ManufacturerProvider {
    private var session: SonySession?
    private var pump: Task<Void, Never>?
    private let timing: Timing

    public init(timing: Timing = Timing()) { self.timing = timing }

    public func open(_ request: OpenSession, client: ExtensionClient) async throws -> DeviceSnapshot {
        if let session { await session.shutdown(closeTransport: true); self.session = nil }
        // The exposed service decides the protocol family; V2 wins when both are present.
        let exposed = Set(request.device.serviceIDs.map { $0.lowercased() })
        let family: MDRFamily
        if exposed.contains(SonyService.v2) { family = .v2 }
        else if exposed.contains(SonyService.v1) { family = .v1 }
        else { throw ProviderError.noMDRService }
        let catalogModel = Catalog.profileModel(id: request.modelID)
        guard catalogModel != nil || [Catalog.v1FamilyID, Catalog.v2FamilyID].contains(request.modelID) else {
            throw ProviderError.unknownProfile(request.modelID)
        }
        startPump(client.peer)
        let session = try SonySession(request: request, family: family, catalogModel: catalogModel, client: client, timing: timing)
        self.session = session
        do { return try await session.open() } catch {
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
            do { for try await event in peer.events { await self?.route(event) } } catch {}
            await self?.peerEnded()
        }
    }

    private func route(_ event: WireEnvelope) async {
        guard let session, event.context == session.context else { return }
        switch event.method {
        case WireMethod.transportBytes:
            if let bytes = try? event.decode(TransportBytes.self) { await session.receive(bytes) }
        case WireMethod.transportLost:
            if let channel = try? event.decode(TransportChannel.self) { await session.lost(channel) }
        default: break
        }
    }

    private func peerEnded() async {
        if let session { await session.shutdown(closeTransport: false) }
        session = nil
    }
}

actor SonySession {
    nonisolated let context: SessionContext
    private let request: OpenSession
    private let family: MDRFamily
    private let catalogModel: SonyModel?
    private let client: ExtensionClient
    private let timing: Timing
    private let device: MDRDevice
    private var channel: TransportChannel?
    private var earlyBytes: [TransportBytes] = []
    private var loop: Task<Void, Never>?
    private var discovery: Discovery?
    private var profile: ModelProfile
    private var revision: UInt64 = 0
    private var statusRevision: UInt64 = 0
    private var stateChanged = false
    private var alive = true
    private var opened = false
    private var lastSync = Date()
    private var initWaiters: [CheckedContinuation<Void, Never>] = []
    private let gate = CommandGate()
    private var applyWaiter: CheckedContinuation<Bool, Never>?
    private var reportWaiter: (check: () -> Bool, continuation: CheckedContinuation<Bool, Never>)?
    private(set) var identityNote: String?

    init(request: OpenSession, family: MDRFamily, catalogModel: SonyModel?, client: ExtensionClient, timing: Timing) throws {
        self.request = request; self.context = request.context; self.family = family
        self.catalogModel = catalogModel; self.client = client; self.timing = timing
        do { device = try MDRDevice(family: family) } catch { throw ProviderError.libmdr(String(describing: error)) }
        profile = catalogModel.map(Catalog.profile) ?? Catalog.familyProfile(family)
    }

    func open() async throws -> DeviceSnapshot {
        channel = try await client.openTransport(serviceID: family.serviceUUID)
        let early = earlyBytes; earlyBytes.removeAll()
        for bytes in early where bytes.channelID == channel?.id { _ = device.push(bytes.bytes) }
        do { try device.requestInit() } catch { throw ProviderError.libmdr(String(describing: error)) }
        loop = Task { [weak self] in await self?.run() }
        let timeout = timing.initialization
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.waitForInitialization() }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9)) }
            await group.next()
            self.releaseInitWaiters()
            group.cancelAll()
        }
        guard alive else { throw ProviderError.libmdr(device.lastError) }
        opened = true
        return snapshot()
    }

    private func waitForInitialization() async {
        if discovery != nil || !alive { return }
        await withCheckedContinuation { initWaiters.append($0) }
    }

    private func releaseInitWaiters() {
        let waiters = initWaiters; initWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    func receive(_ bytes: TransportBytes) async {
        guard alive else { return }
        if channel == nil { if earlyBytes.count < 64 { earlyBytes.append(bytes) }; return }
        guard bytes.channelID == channel?.id else { return }
        if !device.push(bytes.bytes) { await fail("Inbound buffer overflow") }
    }

    func lost(_ lost: TransportChannel) async {
        guard lost.id == channel?.id else { return }
        channel = nil
        await fail("Bluetooth channel closed")
    }

    func shutdown(closeTransport: Bool) async {
        alive = false
        loop?.cancel(); loop = nil
        device.markClosed()
        releaseInitWaiters()
        resolveApply(false); resolveReport(false)
        await gate.close()
        if closeTransport, let channel { try? await client.closeTransport(channel) }
        channel = nil
    }

    private func fail(_ reason: String) async {
        guard alive else { return }
        alive = false
        device.markClosed()
        releaseInitWaiters()
        resolveApply(false); resolveReport(false)
        statusRevision += 1
        try? await client.publishStatus(.init(state: .failed, reason: reason), revision: statusRevision)
    }

    // MARK: Poll loop

    private func run() async {
        while alive, !Task.isCancelled {
            var progressed = false
            for _ in 0..<64 {
                switch device.poll() {
                case .failure(let error):
                    await fail("libmdr stopped: \(error.detail)")
                    return
                case .success(let event):
                    guard event != SonyEventNone else { break }
                    progressed = true
                    handle(event)
                    continue
                }
                break
            }
            if device.isInitialized, device.isReady {
                if device.isDirty { _ = device.commit(); progressed = true }
                else if device.pendingSync() != 0 { _ = device.requestSync(device.pendingSync()); progressed = true }
                else if Date().timeIntervalSince(lastSync) > timing.batterySync {
                    lastSync = Date(); _ = device.requestSync(MDRHeadphonesSyncFlags(SonySyncBattery))
                }
            }
            let outbound = device.drainOutbound()
            if !outbound.isEmpty, let channel {
                progressed = true
                do { try await client.write(channelID: channel.id, bytes: outbound) }
                catch { await fail("Write failed: \(error)"); return }
            }
            if stateChanged, opened {
                stateChanged = false
                try? await client.publish(snapshot())
            }
            if !progressed { try? await Task.sleep(nanoseconds: UInt64(timing.idlePoll * 1e9)) }
        }
    }

    private func handle(_ event: MDREvent) {
        switch UInt32(event) {
        case SonyEventInitializeComplete:
            refreshDiscovery()
            releaseInitWaiters()
        case SonyEventApplyComplete:
            resolveApply(true)
        case SonyEventNeedSync, SonyEventUnhandled, SonyEventInteraction, SonyEventDeviceMessage, SonyEventAlert:
            break
        default:
            // Property change events: device reports are what confirm a write.
            if discovery != nil { stateChanged = true }
            if let waiter = reportWaiter, waiter.check() { resolveReport(true) }
        }
    }

    private func refreshDiscovery() {
        let found = Discovery(device)
        discovery = found
        var refined = profile
        if let name = device.text(SonyTextModelName) {
            if let model = Catalog.model(reportedName: name) {
                refined = Catalog.profile(model)
                if let expected = model.upstreamFamily, expected != family {
                    identityNote = "\(model.code) reached over MDR \(family.rawValue); upstream reported \(expected.rawValue)"
                }
            } else {
                // A name we cannot place keeps the family profile instead of a guessed model.
                refined = Catalog.familyProfile(family)
                identityNote = "Unrecognized model name \(name)"
            }
        }
        if let components = found.components(model: Catalog.profileModel(id: refined.id)) { refined.components = components }
        refined.features = found.features
        profile = refined
        stateChanged = true
    }

    // MARK: Commands

    func command(_ operation: DeviceOperation) async -> CommandResult {
        guard alive, channel != nil else { return .init(status: .rejected, message: "Bluetooth channel closed") }
        guard let discovery, device.isInitialized else { return .init(status: .rejected, message: "Device is still initializing") }
        let featureID: String, value: FeatureValue
        switch operation {
        case .set(let id, let v): featureID = id; value = v
        case .find: return .init(status: .rejected, message: "libmdr exposes no find function for Sony devices")
        case .refresh:
            guard device.isReady else { return .init(status: .rejected, message: "Device is busy") }
            _ = device.requestSync(MDRHeadphonesSyncFlags(SonySyncDefault))
            return .init(status: .accepted, message: "Sync requested; values arrive as device reports")
        }
        guard profile.features.contains(where: { $0.id == featureID }) else {
            return .init(status: .rejected, message: "\(featureID) was not advertised by this device")
        }
        // One write in flight: the apply and report waiters belong to the gate's owner alone.
        guard await gate.acquire() else { return .init(status: .cancelled, message: "Cancelled before it was sent") }
        let result = await write(featureID, value, discovery: discovery)
        await gate.release()
        return result
    }

    private func write(_ featureID: String, _ value: FeatureValue, discovery: Discovery) async -> CommandResult {
        // A deadline may have passed while queued; nothing has been staged yet, so stop here.
        guard !Task.isCancelled else { return .init(status: .cancelled, message: "Cancelled before it was sent") }
        guard alive else { return .init(status: .cancelled, message: "Session closed") }
        if let reason = Values.stage(featureID, value, device: device, discovery: discovery) {
            return .init(status: .rejected, message: reason)
        }
        let acknowledged = await waitApply()
        guard alive else { return .init(status: .cancelled, message: "Session closed") }
        // Staged bytes may already have reached the device; cancellation cannot undo that.
        if Task.isCancelled { return .init(status: .cancelled, message: "Cancelled after sending; the device may have applied it") }
        guard acknowledged else { return .init(status: .timedOut, message: "No acknowledgement from the device") }
        // An ACK confirms delivery only; some firmware acknowledges without acting.
        let device = self.device
        let matches: () -> Bool = { Values.feature(featureID, device: device, view: SonyPropertyCurrent) == value }
        if matches() { return .init(status: .confirmed, message: "Device reported the new value") }
        let reported = await waitReport(matches)
        return reported ? .init(status: .confirmed, message: "Device reported the new value")
                        : .init(status: .accepted, message: "Device acknowledged; no report of the new value yet")
    }

    private func waitApply() async -> Bool {
        let timeout = timing.acknowledgement
        return await withTaskGroup(of: Bool?.self) { group in
            group.addTask { await self.applySignal() }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9)); return nil }
            let first = await group.next() ?? nil
            self.resolveApply(false)
            group.cancelAll()
            return first ?? false
        }
    }

    private func applySignal() async -> Bool {
        guard alive else { return false }
        return await withCheckedContinuation { applyWaiter = $0 }
    }

    private func resolveApply(_ value: Bool) {
        let waiter = applyWaiter; applyWaiter = nil
        waiter?.resume(returning: value)
    }

    private func waitReport(_ check: @escaping () -> Bool) async -> Bool {
        let timeout = timing.confirmation
        return await withTaskGroup(of: Bool?.self) { group in
            group.addTask { await self.reportSignal(check) }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9)); return nil }
            let first = await group.next() ?? nil
            self.resolveReport(false)
            group.cancelAll()
            return first ?? false
        }
    }

    private func reportSignal(_ check: @escaping () -> Bool) async -> Bool {
        guard alive else { return false }
        return await withCheckedContinuation { reportWaiter = (check, $0) }
    }

    private func resolveReport(_ value: Bool) {
        let waiter = reportWaiter; reportWaiter = nil
        waiter?.continuation.resume(returning: value)
    }

    // MARK: Snapshot

    private func snapshot() -> DeviceSnapshot {
        revision += 1
        let initialized = discovery != nil
        let batteries = initialized ? device.batteries() : []
        let firmware = initialized ? device.text(SonyTextFirmwareVersion) : nil
        let wearing = initialized && discovery?.wearingStatus == true ? device.wearingStatus() : nil
        let components = profile.components.map { descriptor -> ComponentState in
            let part: UInt32 = switch descriptor.role {
            case .left: SonyBatteryLeft
            case .right: SonyBatteryRight
            case .caseUnit: SonyBatteryCase
            default: SonyBatteryMain
            }
            let battery = batteries.first { UInt32($0.part) == part && $0.present == SonyTrue }
            let charging: Bool? = switch battery.map({ UInt32($0.charging) }) {
            case SonyChargingYes?: true
            case SonyChargingNo?, SonyChargingComplete?: false
            default: nil
            }
            return ComponentState(id: descriptor.id, batteryPercent: battery.map { Int($0.level_percent) }, charging: charging,
                                  wearing: Self.wearing(wearing, role: descriptor.role),
                                  firmware: descriptor.role == .caseUnit ? nil : firmware)
        }
        let features = profile.features.map { descriptor in
            FeatureState(id: descriptor.id, value: initialized ? Values.feature(descriptor.id, device: device, view: SonyPropertyCurrent) : nil,
                         availability: initialized ? .ready : .loading, source: .device, revision: revision,
                         observedAt: initialized ? Date() : nil)
        }
        return DeviceSnapshot(context: context, profile: profile, revision: revision, components: components, features: features)
    }

    static func wearing(_ status: MDRWearingStatus?, role: ComponentRole) -> Bool? {
        guard let status else { return nil }
        switch (UInt32(status), role) {
        case (SonyWearingWorn, _): return true
        case (SonyWearingRemoved, _): return false
        case (SonyWearingLeftRemoved, .left), (SonyWearingRightRemoved, .right): return false
        case (SonyWearingLeftRemoved, .right), (SonyWearingRightRemoved, .left): return true
        default: return nil
        }
    }
}
