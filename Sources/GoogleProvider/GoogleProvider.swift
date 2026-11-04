import Foundation
import HeadphoneCore
import ExtensionProtocol
import ManufacturerSDK
import Maestro

public actor GoogleProvider: ManufacturerProvider {
    private var snapshot: DeviceSnapshot?
    private var client: ExtensionClient?
    private var transport: BrokerTransport?
    private var connection: RpcConnection?
    private var service: MaestroService?
    private var ringing: GFPSRinging?
    private var tasks: [Task<Void, Never>] = []
    private var hydration: GoogleHydration?
    private var gestureControl: MaestroPw_GestureControl?
    private var statusRevision: UInt64 = 0
    public init() {}

    public func open(_ request: OpenSession, client: ExtensionClient) async throws -> DeviceSnapshot {
        if let old = snapshot?.context { await close(old) }
        guard let profile = GoogleProfiles.manifest.models.first(where: { $0.id == request.modelID }) else { throw IPCError.incompatible }
        self.client = client
        let transport = BrokerTransport(client: client)
        self.transport = transport
        await transport.start()
        do {
            let (_, wire) = try await transport.open(GoogleProfiles.maestroService)
            let connection = RpcConnection(transport: wire)
            self.connection = connection
            await connection.start()
            let channel = try await ChannelResolver.resolve(on: connection)
            let service = MaestroService(connection: connection, channel: channel)
            self.service = service
            // The one initial runtime read precedes the sole long-lived subscription.
            let runtime = try await googleDeadline { try await service.currentRuntimeInfo() }
            try Task.checkCancellation()
            snapshot = DeviceSnapshot(context: request.context, profile: profile, revision: 1,
                components: profile.components.map { .init(id: $0.id) },
                features: profile.features.map { .init(id: $0.id) })
            applyRuntime(runtime)
            GoogleFeatureAvailability.apply(to: &snapshot!)
            tasks.append(Task { await self.runStreams(context: request.context, service: service) })
            let hydration = GoogleHydration { await self.hydrate(context: request.context) }
            self.hydration = hydration
            await hydration.request()
            tasks.append(Task { await self.openFind(context: request.context, transport: transport) })
            return snapshot!
        } catch {
            await connection?.stop(); await transport.close()
            self.connection = nil; self.transport = nil; self.service = nil; self.client = nil
            throw error
        }
    }

    public func close(_ context: SessionContext) async {
        guard snapshot?.context == context || client?.context == context else { return }
        snapshot = nil; client = nil; service = nil; gestureControl = nil
        let tasks = self.tasks; self.tasks.removeAll()
        let hydration = self.hydration; self.hydration = nil
        let ringing = self.ringing; self.ringing = nil
        let connection = self.connection; self.connection = nil
        let transport = self.transport; self.transport = nil
        tasks.forEach { $0.cancel() }
        await ringing?.close()
        await connection?.stop()
        await transport?.close()
        await hydration?.stop()
        for task in tasks { await task.value }
    }
    private func current(_ context: SessionContext) -> Bool { snapshot?.context == context && !Task.isCancelled }
    private func publish() async {
        guard var value = snapshot, let client else { return }
        GoogleFeatureAvailability.apply(to: &value)
        value.revision += 1; snapshot = value
        try? await client.publish(value)
    }
    private func put(_ id: String, _ value: FeatureValue?, availability: Availability = .ready) {
        guard let index = snapshot?.features.firstIndex(where: { $0.id == id }) else { return }
        let revision = (snapshot?.features[index].revision ?? 0) + 1
        snapshot?.features[index] = FeatureState(id: id, value: value, availability: availability, revision: revision, observedAt: Date())
    }
    private func fail(_ error: Error, context: SessionContext) async {
        guard current(context), let client else { return }
        statusRevision += 1
        try? await client.publishStatus(.init(state: .failed, reason: String(describing: error)), revision: statusRevision)
    }
    private func runStreams(context: SessionContext, service: MaestroService) async {
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    let stream = try await service.subscribeRuntimeInfo()
                    for try await runtime in stream {
                        guard await self.current(context) else { return }
                        await self.runtime(runtime, context: context)
                    }
                    throw RpcError.transportClosed
                }
                group.addTask {
                    let stream = try await service.subscribeToSettingsChanges()
                    for try await setting in stream {
                        guard await self.current(context) else { return }
                        await self.setting(setting, context: context)
                    }
                    throw RpcError.transportClosed
                }
                group.addTask {
                    var heartbeat = SessionHeartbeat()
                    while !Task.isCancelled {
                        try await Task.sleep(for: .seconds(15))
                        try await heartbeat.check { _ = try await googleDeadline { try await service.getSoftwareInfo() } }
                    }
                }
                defer { group.cancelAll() }
                try await group.next()
            }
        } catch { await fail(error, context: context) }
    }
    private func runtime(_ runtime: MaestroPw_RuntimeInfo, context: SessionContext) async {
        let docked = snapshot?.components.filter { $0.id != "case" }.allSatisfy { $0.placement == .docked } == true
        applyRuntime(runtime)
        await publish()
        if docked, snapshot?.components.contains(where: { $0.id != "case" && $0.placement == .undocked }) == true {
            if current(context) { await hydration?.request() }
        }
    }
    private func applyRuntime(_ runtime: MaestroPw_RuntimeInfo) {
        guard var value = snapshot else { return }
        for index in value.components.indices {
            let id = value.components[index].id
            if runtime.hasBatteryInfo {
                let battery = id == "left" ? runtime.batteryInfo.left : id == "right" ? runtime.batteryInfo.right : runtime.batteryInfo.case
                value.components[index].batteryPercent = battery.state == .unknown ? nil : Int(battery.level)
                value.components[index].charging = battery.state == .unknown ? nil : battery.state == .batteryCharging
            }
            if runtime.hasPlacement, id != "case" {
                let docked = id == "left" ? runtime.placement.leftBudInCase : runtime.placement.rightBudInCase
                value.components[index].placement = docked ? .docked : .undocked
                value.components[index].wearing = docked ? false : nil
            }
        }
        snapshot = value
    }
    private func openFind(context: SessionContext, transport: BrokerTransport) async {
        do {
            let (_, wire) = try await transport.open(GoogleProfiles.gfpsService, optional: true)
            guard current(context) else { return }
            let ringing = GFPSRinging(send: wire.send)
            self.ringing = ringing
            put(CommonFeature.find, nil)
            await publish()
            tasks.append(Task {
                for await state in ringing.states {
                    guard self.current(context) else { return }
                    if let state {
                        self.put(CommonFeature.find, .choices([state & 2 != 0 ? "left" : nil, state & 1 != 0 ? "right" : nil].compactMap { $0 }))
                    } else {
                        self.put(CommonFeature.find, nil, availability: .blocked(reason: "Find channel unavailable"))
                        self.ringing = nil
                    }
                    await self.publish()
                }
            })
            var parser = GFPSModelIDParser()
            for await bytes in wire.inbound {
                guard current(context) else { return }
                var identityChanged = false
                for id in parser.receive(bytes) where snapshot?.artworkVariantID != String(id) {
                    snapshot?.artworkVariantID = String(id); put(GoogleProfiles.identity, .text(String(id))); identityChanged = true
                }
                await ringing.receive(bytes)
                if identityChanged, current(context) { await publish() }
            }
            await ringing.close()
        } catch {
            guard current(context) else { return }
            put(CommonFeature.find, nil, availability: .blocked(reason: "Find channel unavailable"))
            await publish()
        }
    }
    private func setting(_ setting: MaestroPw_SettingValue, context: SessionContext) async {
        guard current(context), let kind = setting.valueOneof else { return }
        switch kind {
        case .currentAncrState(let v): put(CommonFeature.noiseControl, Self.noise(v))
        case .speechDetection(let v): put(CommonFeature.conversationDetection, .boolean(v))
        case .multipointEnable(let v): put(CommonFeature.multipoint, .boolean(v))
        case .gestureEnable(let v): put(CommonFeature.touchControls, .boolean(v))
        case .gestureControl(let v): gestureControl = v; put(CommonFeature.gestures, Self.gestures(v))
        case .ancrGestureLoop(let v): put(CommonFeature.noiseCycle, Self.cycle(v))
        case .ohdEnable(let v): put(CommonFeature.wearingDetection, .boolean(v))
        case .volumeEqEnable(let v): put(CommonFeature.volumeEQ, .boolean(v))
        case .currentUserEq(let v): put(CommonFeature.equalizer, Self.eq(v))
        case .volumeAsymmetry(let v): put(CommonFeature.balance, .number(Self.balance(v)))
        case .sumToMono(let v): put(CommonFeature.mono, .boolean(v))
        case .volumeExposureNotifications(let v): put(CommonFeature.hearingNotifications, .boolean(v))
        case .ottsMode(let v): put(GoogleProfiles.otts, .boolean(v != 0))
        default: return
        }
        await publish()
    }
    static func noise(_ value: MaestroPw_AncState) -> FeatureValue? {
        switch value {
        case .active: return .choice("cancellation")
        case .aware: return .choice("transparency")
        case .off: return .choice("off")
        case .adaptive: return .choice("adaptive")
        default: return nil
        }
    }
    static func eq(_ value: MaestroPw_EqBands) -> FeatureValue {
        .equalizer(Dictionary(uniqueKeysWithValues: zip(GoogleProfiles.bandIDs, [value.lowBass, value.bass, value.mid, value.treble, value.upperTreble].map(Double.init))))
    }
    static func cycle(_ value: MaestroPw_AncrGestureLoop) -> FeatureValue {
        .choices([(value.active, "cancellation"), (value.off, "off"), (value.aware, "transparency"), (value.adaptive, "adaptive")].filter { $0.0 }.map { $0.1 })
    }
    static func gestures(_ value: MaestroPw_GestureControl) -> FeatureValue { GoogleGestures.value(value) }
    static func balance(_ raw: Int32) -> Double { raw % 2 == 0 ? -Double(raw / 2) : Double((raw + 1) / 2) }

    private func hydrate(context: SessionContext) async {
        guard current(context), let service else { return }
        await fill(CommonFeature.noiseControl, context: context) { let v = try await service.getAncState(); return Self.noise(v) }
        await fill(CommonFeature.conversationDetection, context: context) { let v = try await service.getSpeechDetection(); return .boolean(v) }
        await fill(CommonFeature.multipoint, context: context) { let v = try await service.getMultipointEnabled(); return .boolean(v) }
        await fill(CommonFeature.touchControls, context: context) { let v = try await service.getGestureEnabled(); return .boolean(v) }
        await fillGestures(context: context, service: service)
        await fill(CommonFeature.noiseCycle, context: context) { let v = try await service.getAncrGestureLoop(); return Self.cycle(v) }
        await fill(CommonFeature.wearingDetection, context: context) { let v = try await service.getOnHeadDetection(); return .boolean(v) }
        await fill(CommonFeature.volumeEQ, context: context) { let v = try await service.getVolumeEqEnabled(); return .boolean(v) }
        await fill(CommonFeature.equalizer, context: context) { let v = try await service.getCurrentUserEq(); return Self.eq(v) }
        await fill(CommonFeature.balance, context: context) { let v = try await service.getVolumeAsymmetry(); return .number(Self.balance(v)) }
        await fill(CommonFeature.mono, context: context) { let v = try await service.getSumToMono(); return .boolean(v) }
        await fill(CommonFeature.hearingNotifications, context: context) { let v = try await service.getVolumeExposureNotifications(); return .boolean(v) }
        await fill(GoogleProfiles.otts, context: context) { let v = try await service.getOttsMode(); return .boolean(v) }
        if current(context), let software = try? await googleDeadline(3, operation: { try await service.getSoftwareInfo() }),
           current(context), let hardware = try? await googleDeadline(3, operation: { try await service.getHardwareInfo() }), current(context) {
            for index in snapshot!.components.indices {
                let id = snapshot!.components[index].id
                snapshot!.components[index].firmware = id == "left" ? software.firmware.left.versionString : id == "right" ? software.firmware.right.versionString : software.firmware.case.versionString
                snapshot!.components[index].serial = id == "left" ? hardware.serialNumber.left : id == "right" ? hardware.serialNumber.right : hardware.serialNumber.case
            }
            await publish()
        }
    }
    private func fillGestures(context: SessionContext, service: MaestroService) async {
        guard current(context), let before = snapshot?.features.first(where: { $0.id == CommonFeature.gestures }), before.value == nil else { return }
        guard let raw = try? await googleDeadline(3, operation: { try await service.getGestureControl() }),
              current(context), snapshot?.features.first(where: { $0.id == CommonFeature.gestures })?.revision == before.revision else { return }
        gestureControl = raw
        put(CommonFeature.gestures, Self.gestures(raw))
        await publish()
    }
    private func fill(_ id: String, context: SessionContext, read: @escaping @Sendable () async throws -> FeatureValue?) async {
        guard current(context), let before = snapshot?.features.first(where: { $0.id == id }), before.value == nil else { return }
        let result = try? await googleDeadline(3, operation: read)
        guard current(context), let after = snapshot?.features.first(where: { $0.id == id }),
              after.revision == before.revision, let value = result else { return }
        put(id, value)
        await publish()
    }
    public func command(_ operation: DeviceOperation, context: SessionContext) async throws -> CommandResult {
        guard current(context), let service else { throw IPCError.staleSession }
        switch operation {
        case .refresh:
            await hydration?.request()
            return CommandResult(status: .accepted)
        case .find(let ids, let active):
            guard let ringing, ids.allSatisfy({ ["left", "right"].contains($0) }) else {
                return CommandResult(status: .rejected, message: "Find is unavailable")
            }
            let target: UInt8 = active ? (ids.contains("left") ? 2 : 0) | (ids.contains("right") ? 1 : 0) : 0
            do {
                try await ringing.ring(target)
                guard current(context) else { throw IPCError.staleSession }
                return CommandResult(status: .confirmed)
            } catch { return CommandResult(status: .rejected, message: String(describing: error)) }
        case .set(let id, let value):
            guard let descriptor = snapshot?.profile.features.first(where: { $0.id == id }), descriptor.access != .readOnly else {
                return CommandResult(status: .rejected, message: "Setting is read-only or unsupported")
            }
            if let reason = GoogleFeatureAvailability.blockingReason(for: id, features: snapshot?.features ?? []) {
                return CommandResult(status: .rejected, message: reason)
            }
            let startingRevision = snapshot?.features.first { $0.id == id }?.revision
            do {
                do { try await retryWrite(id, value, service: service, context: context) }
                catch {
                    guard current(context), let channel = MaestroChannel.alternativeBudChannel(for: service.channel), let connection else { throw error }
                    let alternate = MaestroService(connection: connection, channel: channel)
                    _ = try? await googleDeadline(2) { try await alternate.getSoftwareInfo() }
                    try await retryWrite(id, value, service: alternate, context: context)
                    guard current(context) else { throw IPCError.staleSession }
                    self.service = alternate
                }
                guard current(context) else { throw IPCError.staleSession }
                // A successful unary RPC response is device acceptance, not just a byte write.
                if snapshot?.features.first(where: { $0.id == id })?.revision == startingRevision {
                    if id == CommonFeature.equalizer, case .choice(let presetID) = value,
                       let preset = GoogleProfiles.presets.first(where: { $0.0 == presetID }) {
                        put(id, .equalizer(Dictionary(uniqueKeysWithValues: zip(GoogleProfiles.bandIDs, preset.2))))
                    } else {
                        if id == CommonFeature.gestures, case .assignments(let assignments) = value {
                            gestureControl = try GoogleGestures.updating(assignments, current: gestureControl ?? MaestroPw_GestureControl())
                        }
                        put(id, value)
                    }
                }
                await publish()
                return CommandResult(status: .confirmed)
            } catch {
                if error is CancellationError { throw error }
                let message: String
                if case RpcError.serverError(9) = error { message = "Device rejected the change. Try again in a moment or use the device gesture." }
                else if case RpcError.serverError(12) = error { message = "This firmware does not support this setting." }
                else { message = String(describing: error) }
                let retryable: Bool
                if case RpcError.serverError(let status) = error { retryable = status == 9 || status == 14 }
                else { retryable = false }
                return CommandResult(status: .rejected, message: message, retryable: retryable)
            }
        }
    }
    private func retryWrite(_ id: String, _ value: FeatureValue, service: MaestroService, context: SessionContext) async throws {
        do { try await write(id, value, service: service) }
        catch {
            let docked = snapshot?.components.filter { $0.id != "case" }.allSatisfy { $0.placement == .docked } == true
            guard !docked, case RpcError.serverError(let status) = error, [9, 14].contains(status), current(context) else { throw error }
            try await Task.sleep(for: .milliseconds(400))
            guard current(context) else { throw IPCError.staleSession }
            try await write(id, value, service: service)
        }
    }
    private func write(_ id: String, _ value: FeatureValue, service: MaestroService) async throws {
        switch (id, value) {
        case (CommonFeature.conversationDetection, .boolean(let enabled)): try await service.setSpeechDetection(enabled)
        case (CommonFeature.multipoint, .boolean(let enabled)): try await service.setMultipointEnabled(enabled)
        case (CommonFeature.touchControls, .boolean(let enabled)): try await service.setGestureEnabled(enabled)
        case (CommonFeature.wearingDetection, .boolean(let enabled)): try await service.setOnHeadDetection(enabled)
        case (CommonFeature.volumeEQ, .boolean(let enabled)): try await service.setVolumeEqEnabled(enabled)
        case (CommonFeature.mono, .boolean(let enabled)): try await service.setSumToMono(enabled)
        case (CommonFeature.hearingNotifications, .boolean(let enabled)): try await service.setVolumeExposureNotifications(enabled)
        case (CommonFeature.noiseControl, .choice(let mode)):
            guard snapshot?.profile.features.first(where: { $0.id == CommonFeature.noiseControl })?.choices.contains(where: { $0.id == mode }) == true else { throw IPCError.remote("Unsupported noise mode") }
            try await service.setAncState(mode == "cancellation" ? .active : mode == "transparency" ? .aware : mode == "adaptive" ? .adaptive : .off)
        case (CommonFeature.noiseCycle, .choices(let modes)):
            let supported = snapshot!.profile.features.first { $0.id == CommonFeature.noiseCycle }!.choices.map(\.id)
            guard Set(modes).count >= 2, modes.allSatisfy(supported.contains) else { throw IPCError.remote("Select at least two supported modes") }
            var loop = MaestroPw_AncrGestureLoop()
            loop.active = modes.contains("cancellation"); loop.off = modes.contains("off")
            loop.aware = modes.contains("transparency"); loop.adaptive = modes.contains("adaptive")
            try await service.setAncrGestureLoop(loop)
        case (CommonFeature.gestures, .assignments(let assignments)):
            let control = try GoogleGestures.updating(assignments, current: gestureControl ?? MaestroPw_GestureControl())
            try await service.setGestureControl(control)
        case (CommonFeature.equalizer, .choice(let preset)):
            guard let preset = GoogleProfiles.presets.first(where: { $0.0 == preset }) else { throw IPCError.remote("Unknown preset") }
            try await write(id, .equalizer(Dictionary(uniqueKeysWithValues: zip(GoogleProfiles.bandIDs, preset.2))), service: service)
        case (CommonFeature.equalizer, .equalizer(let bands)):
            guard bands.count == 5, GoogleProfiles.bandIDs.allSatisfy({ bands[$0].map { (-6...6).contains($0) } == true }) else { throw IPCError.remote("Unsupported EQ values") }
            var eq = MaestroPw_EqBands()
            eq.lowBass = Float(bands["lowBass"]!); eq.bass = Float(bands["bass"]!); eq.mid = Float(bands["mid"]!)
            eq.treble = Float(bands["treble"]!); eq.upperTreble = Float(bands["upperTreble"]!)
            try await service.setCurrentUserEq(eq)
        case (CommonFeature.balance, .number(let balance)):
            guard balance.isFinite, (-100...100).contains(balance) else { throw IPCError.remote("Unsupported balance") }
            let raw = balance <= 0 ? Int32(-balance) * 2 : Int32(balance) * 2 - 1
            try await service.setVolumeAsymmetry(raw)
        default: throw IPCError.remote("Unsupported feature value")
        }
    }
}
