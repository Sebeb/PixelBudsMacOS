import Foundation
import OSLog
import SwiftUI
import MaestroIOBluetooth

private let log = Logger(subsystem: "com.kshmlg.PixelBudsBar", category: "session")

@MainActor
final class BudsViewModel: ObservableObject {
    enum ConnectionState: Equatable {
        case idle
        case connecting
        case connected
        case error(String)
    }

    struct BudsSnapshot: Equatable {
        var model: BudsConnection.Model = .unknown
        var reportedModelID: UInt32?
        var leftBatteryKnown: Bool = false
        var rightBatteryKnown: Bool = false
        var updatedAt: Date
        var leftBattery: Int32
        var leftCharging: Bool
        var rightBattery: Int32
        var rightCharging: Bool
        var caseBattery: Int32
        var caseChargingKnown: Bool
        var caseCharging: Bool
        var leftInCase: Bool
        var rightInCase: Bool
        var anc: MaestroPw_AncState
        var deviceName: String
        var supportsAdaptiveAnc: Bool
        /// Optional bools: `nil` means we never managed to read the current
        /// value (read may fail on certain firmwares with server status 2).
        /// Writes still work; the UI shows the toggle as indeterminate.
        var conversationDetection: Bool?
        var multipoint: Bool?
        var touchControls: Bool?
        /// Long-press action per ear (ANC control vs Assistant) and which ANC
        /// modes the long-press cycles through. Both `nil` until the initial
        /// read completes.
        var gestureControl: MaestroPw_GestureControl?
        var ancGestureLoop: MaestroPw_AncrGestureLoop?
        /// Pause-when-removed feature. `nil` until read.
        var onHeadDetection: Bool?
        /// "Volume EQ": firmware auto-tweaks the response curve based on level.
        var volumeEqEnabled: Bool?
        /// 5-band parametric EQ (-6…+6 dB per band). `nil` until read.
        var eq: MaestroPw_EqBands?
        /// The named preset that matches the current EQ bands, or `nil` when
        /// the user has a custom (non-matching) configuration or EQ hasn't
        /// loaded yet. Recomputed whenever `eq` changes.
        var eqPreset: EqPreset? { eq.flatMap { EqPreset.match($0) } }
        /// L/R volume balance in the wire format: 0…200 where parity encodes
        /// which side is louder (even = left bias, odd = right bias).
        var volumeAsymmetry: Int32?
        /// Sums both channels to mono so a single bud carries the full mix.
        var monoAudio: Bool?
        /// Warns after prolonged loud listening (hearing health).
        /// `nil` until the initial read completes (may fail on older firmware).
        var volumeExposureNotifications: Bool?
        /// Increases touch-sensor sensitivity — useful when wearing gloves.
        /// Proto field is Int32; we surface it as Bool (0 = off, non-zero = on).
        /// `nil` until the initial read completes.
        var ottsMode: Bool?
        /// Read-once metadata about the device: firmware versions + serial
        /// numbers per bud and the case. `nil` until the initial reads succeed
        /// (these don't change during a session so we never re-fetch).
        var deviceInfo: DeviceInfo?
        /// True if the GFPS Message Stream channel opened successfully. The
        /// Find/Ring controls are gated on this — Maestro alone can't ring.
        var canRingBuds: Bool = false
        /// Confirmed GFPS component bitmask; nil means no device report yet.
        var ringingComponents: UInt8?
        /// Active A2DP codec label derived from CoreAudio stream format.
        /// `nil` while the probe hasn't completed or the codec can't be determined
        /// (hide the label rather than showing "Unknown"). Updated once per session
        /// shortly after the connection is established.
        var activeCodec: String?

        /// Whether each bud is physically in the user's ear, as synthesised from
        /// proximity-sensor edge events streamed by `SubscribeToOobeActions`.
        /// Starts `.unknown` (no event yet received) or `.outOfEar` (if the bud
        /// is in the case at connect time). Transitions to `.inEar` / `.outOfEar`
        /// on ON_HEAD / OFF_HEAD events respectively.
        /// Reverts to `.outOfEar` whenever placement reports the bud is in the case.
        var leftInEar: InEarState = .unknown
        var rightInEar: InEarState = .unknown

        /// Placement supplies a definite out-of-ear state for docked buds.
        var bothInCase: Bool { leftInCase && rightInCase }
    }

    /// Physical wearing state of a single earbud, synthesised from OOBE action events.
    /// `unknown` means no event has arrived yet — the bud is out of the case but
    /// we haven't observed the user putting it in or taking it out.
    enum InEarState: Equatable {
        case unknown
        case inEar
        case outOfEar
    }

    struct DeviceInfo: Equatable {
        var firmwareLeft: String
        var firmwareRight: String
        var firmwareCase: String
        var serialLeft: String
        var serialRight: String
        var serialCase: String
    }

    @Published private(set) var connectionState: ConnectionState = .idle {
        didSet { if connectionState != .connected { snapshot = nil } }
    }
    @Published private(set) var lastKnown: BudsDisplayState?
    @Published private(set) var snapshot: BudsSnapshot? {
        didSet {
            retainDisplayState()
            updateNoiseControlQueue()
        }
    }
    /// Last error from an individual setting write (not a connection drop).
    /// Surfaced as a transient banner in the UI; the underlying connection
    /// stays open. Cleared on the next successful write or via `clearWriteError()`.
    @Published private(set) var lastWriteError: String?
    private static let backgroundMonitoringKey = "pixelBudsBar.backgroundMonitoring"

    private var liveTask: Task<Void, Never>?
    private var connection: BudsConnection? {
        didSet {
            if oldValue !== connection {
                popoverRefresh.reset()
                noiseControlQueue.reset()
            }
        }
    }
    /// Tracks the previous session's teardown so a fast reopen waits for the
    /// old RFCOMM channel to actually release before trying to open a new one.
    private var pendingClose: Task<Void, Never>?
    /// Set when a write triggered a forced reconnect. The next successful
    /// connection clears `lastWriteError` so the user doesn't have to dismiss
    /// the "Reconnecting…" banner manually.
    private var clearWriteErrorOnReconnect = false
    /// How many transport-level write errors we've seen in a row without an
    /// intervening successful operation. We tolerate the first few (the buds
    /// often hiccup briefly when a bud transitions in/out of the case while
    /// the user is clicking) and only force a reconnect once the failures
    /// look persistent. Reset on any successful write or server reply.
    private var consecutiveTransportErrors = 0
    private static let forceReconnectAfterTransportErrors = 4

    /// Counts how many UI surfaces (popover, settings window, …) currently
    /// hold the connection. We open the connection on 0→1 and tear it down
    /// on N→0, so popover and settings can coexist without churning the
    /// RFCOMM channel.
    private var consumerCount: Int = 0
    /// Prevents acquiring the permanent monitoring ticket more than once.
    private var backgroundConsumerActive: Bool = false

    @Published private(set) var pairedDevices: [PairedBuds] = []
    @Published private(set) var selection: DeviceSelection
    private let defaults: UserDefaults
    private let discoverDevices: @MainActor () -> [PairedBuds]
    private let sessionAttempt: ((Bool) async -> (Bool, Error?))?

    static func discoverPairedDevices() -> [PairedBuds] {
        MaestroChannelOpener.pairedBuds().compactMap { device in
            guard let id = device.addressString else { return nil }
            return PairedBuds(id: id, name: device.name ?? "Pixel Buds",
                              model: BudsConnection.Model.from(device: device), connected: device.isConnected())
        }
    }

    init(defaults: UserDefaults = .standard,
         discoverDevices: @escaping @MainActor () -> [PairedBuds] = BudsViewModel.discoverPairedDevices,
         sessionAttempt: ((Bool) async -> (Bool, Error?))? = nil) {
        self.defaults = defaults
        self.discoverDevices = discoverDevices
        self.sessionAttempt = sessionAttempt
        let devices = discoverDevices()
        pairedDevices = devices
        selection = DeviceSelection(devices: devices, savedID: defaults.string(forKey: DeviceSelection.defaultsKey))
        defaults.removeObject(forKey: Self.backgroundMonitoringKey)
        loadSelectedDisplay()
    }

    var selectedDeviceID: String? { selection.deviceID }
    var nativeConnected: Bool { pairedDevices.first { $0.id == selectedDeviceID }?.connected == true }

    func refreshPairedDevices() {
        let devices = discoverDevices()
        if devices != pairedDevices { pairedDevices = devices }
        guard !pairedDevices.contains(where: { $0.id == selectedDeviceID }) else { return }
        changeTarget(DeviceSelection(devices: pairedDevices, savedID: nil).deviceID)
    }

    func selectDevice(_ id: String) {
        guard pairedDevices.contains(where: { $0.id == id }) else { return }
        changeTarget(id)
    }

    private func changeTarget(_ id: String?) {
        defaults.set(id, forKey: DeviceSelection.defaultsKey)
        guard id != selectedDeviceID else { return }
        selection.select(id)
        snapshot = nil
        loadSelectedDisplay()
        lastWriteError = nil
        popoverRefresh.reset()
        forceReconnect()
        if consumerCount == 0 { connectionState = .idle }
    }

    private func loadSelectedDisplay() {
        guard let id = selectedDeviceID else { lastKnown = nil; return }
        let device = pairedDevices.first { $0.id == id }
        var display = BudsDisplayState.load(deviceID: id, defaults: defaults)
            ?? BudsDisplayState(deviceID: id, deviceName: device?.name ?? "Pixel Buds", model: device?.model ?? .unknown)
        if let device {
            display.deviceName = device.name
            display.model = device.model
        }
        lastKnown = display
    }

    private func retainDisplayState() {
        guard let s = snapshot, let id = connection?.device.addressString else { return }
        var display = lastKnown?.deviceID == id ? lastKnown! :
            (BudsDisplayState.load(deviceID: id, defaults: defaults) ?? BudsDisplayState(deviceID: id, deviceName: s.deviceName, model: s.model))
        display.deviceName = s.deviceName
        if let id = s.reportedModelID { display.reportedModelID = id }
        if s.model != .unknown { display.model = s.model }
        display.update(left: s.leftBatteryKnown ? s.leftBattery : nil,
                       right: s.rightBatteryKnown ? s.rightBattery : nil,
                       caseLevel: s.caseChargingKnown ? s.caseBattery : nil, anc: s.anc)
        if display != lastKnown {
            lastKnown = display
            display.save(defaults: defaults)
        }
    }

    var deviceArtworks: [String: DeviceArtwork] {
        Dictionary(uniqueKeysWithValues: pairedDevices.compactMap { device in
            let display = lastKnown?.deviceID == device.id ? lastKnown :
                BudsDisplayState.load(deviceID: device.id, defaults: defaults)
            guard let artwork = DeviceArtwork.resolved(reported: display?.reportedModelID,
                selected: display?.selectedArtworkID, model: device.model) else { return nil }
            return (device.id, artwork)
        })
    }

    var appearanceChoices: [DeviceArtwork] {
        let current = snapshot?.model ?? lastKnown?.model ?? .unknown
        return DeviceArtwork.catalog.filter { $0.retailColor != nil && (current == .unknown || $0.model == current) }
    }

    var effectiveArtworkSelection: UInt32? {
        guard let selected = lastKnown?.selectedArtworkID,
              appearanceChoices.contains(where: { $0.id == selected }) else { return nil }
        return selected
    }

    func selectArtwork(_ id: UInt32?) {
        guard var display = lastKnown else { return }
        display.selectedArtworkID = id
        lastKnown = display
        display.save(defaults: defaults)
    }

    private var popoverRefresh = PopoverRefreshOwnership()
    /// Runtime subscription is canonical. A second subscription would kill it.
    func refreshWhenPopoverOpens() {
        guard connectionState == .connected, let conn = connection,
              let refreshToken = popoverRefresh.begin() else { return }
        Task { [weak self] in
            guard let self else { return }
            defer { self.popoverRefresh.finish(refreshToken) }
            if let anc = try? await conn.service.getAncState(),
               NoiseControlIcon.assetName(for: anc) != nil, self.connection === conn {
                self.patchSnapshot { $0.anc = anc }
            }
            guard self.connection === conn else { return }
            await self.refreshNilSettings()
        }
    }

    /// Returns the smaller of left/right battery, or nil if no snapshot exists.
    var menuBarBatteryPercent: Int32? {
        guard let s = snapshot else { return nil }
        return min(s.leftBattery, s.rightBattery)
    }

    /// Hold a permanent consumer ticket so monitoring continues without visible UI.
    func bootstrapBackgroundMonitoring() {
        guard !backgroundConsumerActive else { return }
        backgroundConsumerActive = true
        acquireConnection()
    }

    /// Register a UI consumer. The first acquire opens the connection;
    /// further acquires just bump the count. Pair with `releaseConnection()`.
    func acquireConnection() {
        consumerCount += 1
        guard consumerCount == 1, liveTask == nil, selectedDeviceID != nil else { return }
        connectionState = .connecting
        let generation = selection.generation
        liveTask = Task { [weak self] in
            await self?.runLiveSession(generation: generation)
        }
    }

    /// Unregister a UI consumer. The last release tears down the connection.
    func releaseConnection() {
        guard consumerCount > 0 else { return }
        consumerCount -= 1
        guard consumerCount == 0 else { return }
        // Capture the old task BEFORE cancelling it so pendingClose can await
        // its full exit. Without this, the cancelled task's openImpl() cleanup
        // (adapter.close → CBMsgIdPeerCloseRFCOMM) races with the NEW session's
        // RFCOMM open on the same channelID, silently killing channel resolution.
        selection.invalidate()
        let oldTask = liveTask
        liveTask?.cancel()
        liveTask = nil
        let conn = connection
        connection = nil
        let priorClose = pendingClose
        pendingClose = Task {
            await priorClose?.value
            _ = await oldTask?.value   // wait for old task to fully exit + clean up its adapter
            await conn?.close()
        }
        connectionState = .idle
    }

    /// Rebuilds monitoring without establishing a disconnected Bluetooth link.
    /// Teardown remains serialized so an old RFCOMM close cannot kill a new open.
    func forceReconnect() {
        restartMonitoring(explicitlyConnect: false)
    }

    func connectSelectedDevice() {
        guard connectionState != .connecting, connectionState != .connected else { return }
        restartMonitoring(explicitlyConnect: true)
    }

    private func restartMonitoring(explicitlyConnect: Bool) {
        guard consumerCount > 0 else {
            log.info("forceReconnect: ignored — no active consumer")
            return
        }
        log.info("forceReconnect: tearing down current session and restarting")

        // Capture the live task and connection BEFORE cancelling, so the new
        // session waits for the old one to fully exit and clean up its adapter.
        selection.invalidate()
        let oldTask = liveTask
        liveTask?.cancel()
        liveTask = nil
        let conn = connection
        connection = nil

        // Reset per-session error tracking; the fresh session starts clean.
        consecutiveTransportErrors = 0
        clearWriteErrorOnReconnect = true
        connectionState = selectedDeviceID == nil ? .idle : .connecting

        // Chain onto any teardown already in flight so we never orphan a
        // half-finished close (which would leak an RFCOMM channel).
        let priorClose = pendingClose
        pendingClose = Task {
            await priorClose?.value
            _ = await oldTask?.value   // old task fully exits + closes its adapter
            await conn?.close()
        }

        guard selectedDeviceID != nil else { return }
        let generation = selection.generation
        liveTask = Task { [weak self] in
            await self?.runLiveSession(generation: generation, explicitlyConnect: explicitlyConnect)
        }
    }

    @Published private(set) var pendingAnc: MaestroPw_AncState?
    private lazy var noiseControlQueue = NoiseControlQueue<BudsConnection>(
        write: { [weak self] connection, state in
            try Task.checkCancellation()
            guard self?.connection === connection else { throw CancellationError() }
            try await connection.service.setAncState(state)
        },
        selectionChanged: { [weak self] in self?.pendingAnc = $0 },
        succeeded: { [weak self] state in
            self?.patchSnapshot { $0.anc = state }
            self?.lastWriteError = nil
            self?.consecutiveTransportErrors = 0
        },
        failed: { [weak self] in self?.handleWriteError($0, label: "Noise Control") }
    )

    private func updateNoiseControlQueue() {
        guard let connection, let snapshot else {
            noiseControlQueue.reset()
            return
        }
        noiseControlQueue.update(session: connection, bothInCase: snapshot.bothInCase)
    }

    func setAnc(_ state: MaestroPw_AncState) {
        guard connectionState == .connected, connection != nil else { return }
        noiseControlQueue.select(state)
        lastWriteError = nil
    }

    /// External commands await their own result instead of watching the shared UI banner.
    func performRaycastCommand(_ command: RaycastCommand, deadline: Date) async throws {
        let choiceToken = selection.choiceToken
        if command.isRing, connectionState != .connected {
            throw RaycastCommandError(message: "Pixel Buds are not connected. Ringing was not queued.")
        }
        acquireConnection()
        defer { releaseConnection() }
        while connectionState != .connected {
            try requireSelection(choiceToken)
            guard Date() < deadline else {
                throw RaycastCommandError(message: "Pixel Buds did not connect in time. Try again when connected.")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        try requireSelection(choiceToken)
        guard Date() < deadline, let connection else {
            throw RaycastCommandError(message: "Command expired before the buds were ready.")
        }
        if command.isRing {
            guard snapshot?.canRingBuds == true, let gfps = connection.gfps else {
                throw RaycastCommandError(message: "Ringing is unavailable on the current connection.")
            }
            let target: GFPSChannel.RingTarget
            switch command {
            case .ringLeft: target = .left
            case .ringRight: target = .right
            case .stopRinging: target = .stop
            default: target = .both
            }
            do {
                try await gfps.ring(target)
                try requireSelection(choiceToken, connection: connection)
            } catch {
                try requireSelection(choiceToken, connection: connection)
                if !(error is GFPSRinging.Failure) || error as? GFPSRinging.Failure == .unacknowledged {
                    markRingUnavailable()
                }
                throw error
            }
        } else {
            let state: MaestroPw_AncState
            switch command {
            case .noiseCancellation: state = .active
            case .transparency: state = .aware
            case .adaptive:
                guard snapshot?.supportsAdaptiveAnc == true else {
                    throw RaycastCommandError(message: "Adaptive noise control is not supported by these buds.")
                }
                state = .adaptive
            default: state = .off
            }
            do {
                try await connection.service.setAncState(state)
                try requireSelection(choiceToken, connection: connection)
                if var current = snapshot {
                    current.anc = state
                    current.updatedAt = Date()
                    snapshot = current
                }
            } catch {
                try requireSelection(choiceToken, connection: connection)
                handleWriteError(error, label: "Noise Control")
                throw RaycastCommandError(message: Self.friendlyWriteError(label: "Noise Control", error: error))
            }
        }
    }

    private func requireSelection(_ choiceToken: UUID, connection expected: BudsConnection? = nil) throws {
        guard selection.acceptsChoice(choiceToken), expected == nil || connection === expected else {
            throw RaycastCommandError(message: "The selected Pixel Buds changed. Run the command again.")
        }
    }

    /// Dismiss the current write-error banner. Called from the UI's close button.
    func clearWriteError() {
        lastWriteError = nil
    }

    /// Translates RPC errors that have predictable user-facing causes into
    /// short actionable hints. Falls back to the raw error string for anything
    /// we don't know how to phrase. The two cases worth special-casing:
    /// - status 9 / FAILED_PRECONDITION → "current state doesn't allow this".
    ///   In practice this fires for several reasons: both buds docked, neither
    ///   bud worn, a brief transition window after another change, etc. We
    ///   used to attribute it solely to "not in ear" but that confused users
    ///   who were wearing them — now we list the likeliest causes instead.
    /// - status 12 / UNIMPLEMENTED → firmware on this generation doesn't ship
    ///   the setting. Phrasing it as a firmware limitation is less alarming
    ///   than "internal error".
    static func friendlyWriteError(label: String, error: Error) -> String {
        if let rpc = error as? RpcError, case .serverError(let status) = rpc {
            switch status {
            case 9:
                // FAILED_PRECONDITION. We can't tell from the wire which
                // precondition failed — could be in-case, transient, or a
                // firmware quirk. Acknowledge that the buds said no and
                // offer the on-device gesture as a fallback.
                return String(localized: "Buds rejected the \(label) change. Try again in a moment, or use the touch gesture on a bud.")
            case 12:
                return String(localized: "Your buds don't support \(label) on this firmware.")
            default:
                break
            }
        }
        return String(localized: "Could not set \(label): \(String(describing: error))")
    }

    func setConversationDetection(_ enabled: Bool) {
        writeSetting(label: "conversation detection",
                     write: { try await $0.setSpeechDetection(enabled) },
                     update: { $0.conversationDetection = enabled })
    }

    func setMultipoint(_ enabled: Bool) {
        writeSetting(label: "multipoint",
                     write: { try await $0.setMultipointEnabled(enabled) },
                     update: { $0.multipoint = enabled })
    }

    func setTouchControls(_ enabled: Bool) {
        writeSetting(label: "touch controls",
                     write: { try await $0.setGestureEnabled(enabled) },
                     update: { $0.touchControls = enabled })
    }

    /// Full GestureControl (both ears) must be written together — there's no
    /// per-ear write. The SettingsView mutates the snapshot's copy and hands
    /// us the new value.
    func setGestureControl(_ control: MaestroPw_GestureControl) {
        writeSetting(label: "hold gesture",
                     write: { try await $0.setGestureControl(control) },
                     update: { $0.gestureControl = control })
    }

    func setAncGestureLoop(_ loop: MaestroPw_AncrGestureLoop) {
        writeSetting(label: "ANC cycle modes",
                     write: { try await $0.setAncrGestureLoop(loop) },
                     update: { $0.ancGestureLoop = loop })
    }

    func setOnHeadDetection(_ enabled: Bool) {
        writeSetting(label: "on-head detection",
                     write: { try await $0.setOnHeadDetection(enabled) },
                     update: { $0.onHeadDetection = enabled })
    }

    func setVolumeEqEnabled(_ enabled: Bool) {
        writeSetting(label: "volume-adaptive EQ",
                     write: { try await $0.setVolumeEqEnabled(enabled) },
                     update: { $0.volumeEqEnabled = enabled })
    }

    func setEq(_ bands: MaestroPw_EqBands) {
        writeSetting(label: "equalizer",
                     write: { try await $0.setCurrentUserEq(bands) },
                     update: { $0.eq = bands })
    }

    /// Convenience wrapper that applies all five bands of a named preset at once.
    /// Delegates entirely to `setEq` so optimistic UI patch and firmware echo
    /// rollback reuse the same code path.
    func setEqPreset(_ preset: EqPreset) {
        setEq(preset.bands)
    }

    /// `raw` is the wire-format value (0…200, even=left bias / odd=right bias).
    /// The SettingsView slider converts a -100…+99 user value to this raw form.
    func setVolumeAsymmetry(_ raw: Int32) {
        writeSetting(label: "balance",
                     write: { try await $0.setVolumeAsymmetry(raw) },
                     update: { $0.volumeAsymmetry = raw })
    }

    func setMonoAudio(_ enabled: Bool) {
        writeSetting(label: "mono audio",
                     write: { try await $0.setSumToMono(enabled) },
                     update: { $0.monoAudio = enabled })
    }

    func setVolumeExposureNotifications(_ enabled: Bool) {
        writeSetting(label: "volume exposure notifications",
                     write: { try await $0.setVolumeExposureNotifications(enabled) },
                     update: { $0.volumeExposureNotifications = enabled })
    }

    // NOTE: setOttsMode is intentionally absent. Writing ALLEGRO_OTTS_MODE
    // causes the buds to drop the RFCOMM connection instead of returning a
    // proper error. The read works fine so we keep ottsMode in the snapshot
    // for future use, but the toggle is hidden from the UI until we understand
    // the correct write semantics.

    /// Errors use the shared banner; ringing state comes from the GFPS observer.
    func ringBuds(_ target: GFPSChannel.RingTarget) {
        guard let connection, let gfps = connection.gfps else { return }
        Task { [weak self] in
            do {
                guard self?.connection === connection else { return }
                try await gfps.ring(target)
                await MainActor.run { if self?.connection === connection { self?.lastWriteError = nil } }
            } catch {
                await MainActor.run {
                    guard self?.connection === connection else { return }
                    self?.lastWriteError = String(localized: "Could not ring buds: \(String(describing: error))")
                    if !(error is GFPSRinging.Failure) || error as? GFPSRinging.Failure == .unacknowledged {
                        self?.markRingUnavailable()
                    }
                }
            }
        }
    }

    /// Hide the Ring control in the popover. Called when GFPS closes from
    /// the peer side (whenClosed) or when a write reveals the channel is dead.
    private func markRingUnavailable() {
        guard var s = snapshot, s.canRingBuds else { return }
        s.canRingBuds = false
        s.ringingComponents = nil
        snapshot = s
    }

    /// Common path: write a single setting and patch the snapshot.
    /// `write` performs the RPC; `update` applies the optimistic UI change.
    /// Transport-level failures (RFCOMM writeSync timeout / channel dead) are
    /// routed through `handleWriteError` which also forces a reconnect.
    private func writeSetting(
        label: String,
        write: @escaping (MaestroService) async throws -> Void,
        update: @escaping (inout BudsSnapshot) -> Void
    ) {
        guard let connection else { return }
        let skipRetry = snapshot?.bothInCase ?? false
        Task { [weak self] in
            do {
                do {
                    try await Self.writeWithTransientRetry(label: label, skipRetry: skipRetry) {
                        guard self?.connection === connection else { throw CancellationError() }
                        try await write(connection.service)
                    }
                } catch {
                    guard self?.connection === connection, let conn = self?.connection,
                          let altChannel = MaestroChannel.alternativeBudChannel(for: conn.service.channel) else {
                        throw error
                    }
                    
                    log.info("Write failed on channel \(conn.service.channel) with error: \(error, privacy: .public). Trying alternative bud channel \(altChannel)…")
                    
                    let altService = MaestroService(connection: conn.connection, channel: altChannel)
                    
                    // Warm up the cold alternative channel with a quick, harmless query before writing
                    _ = try? await altService.getSoftwareInfo()
                    
                    try await Self.writeWithTransientRetry(label: label, skipRetry: skipRetry) {
                        guard self?.connection === connection else { throw CancellationError() }
                        try await write(altService)
                    }
                    
                    await MainActor.run {
                        guard self?.connection === connection else { return }
                        connection.updateService(channel: altChannel)
                        log.info("Successfully switched active channel to \(altChannel)")
                    }
                }
                
                await MainActor.run {
                    guard self?.connection === connection, var s = self?.snapshot else { return }
                    update(&s)
                    s.updatedAt = Date()
                    self?.snapshot = s
                    self?.lastWriteError = nil
                    self?.consecutiveTransportErrors = 0
                }
            } catch {
                await MainActor.run {
                    guard self?.connection === connection else { return }
                    self?.handleWriteError(error, label: label)
                }
            }
        }
    }

    /// Some `FAILED_PRECONDITION` (9) and `UNAVAILABLE` (14) replies from the
    /// firmware are transient — the buds emit them when they aren't quite
    /// ready to apply a setting (notably, the very first user click after a
    /// session warms up tends to get rejected even with the buds worn). One
    /// brief retry catches those without bothering the user. We skip the
    /// retry when both buds are docked, because then status 9 is the
    /// firmware's correct, persistent answer and another attempt would just
    /// delay the inevitable error.
    private static func writeWithTransientRetry(
        label: String,
        skipRetry: Bool,
        write: @escaping () async throws -> Void
    ) async throws {
        do {
            try await write()
        } catch {
            guard !skipRetry, Self.isTransientServerError(error) else { throw error }
            log.info("transient '\(label, privacy: .public)' rejection — retrying once: \(error, privacy: .public)")
            try? await Task.sleep(nanoseconds: 400_000_000)
            try await write()
        }
    }

    private static func isTransientServerError(_ error: Error) -> Bool {
        guard let rpc = error as? RpcError,
              case .serverError(let status) = rpc else { return false }
        return status == 9 || status == 14
    }

    /// Routes a write error.
    ///
    /// Transport-level failures (writeSync IOReturn errors, `.transportClosed`)
    /// USED to immediately force a reconnect on the theory that a failed write
    /// meant the link was dead. In practice the buds also reject writes during
    /// brief state transitions — putting a bud in the case while a setting
    /// click is in flight, for example — and the firmware then refuses our
    /// reconnect attempts for an extended window, leaving the app stuck in an
    /// infinite "Reconnecting…" loop until the user quits and relaunches.
    ///
    /// New behaviour: surface a "try again" banner and keep the session alive.
    /// Only force a reconnect once we've seen several transport errors in a
    /// row with nothing successful in between, which is the actual signature
    /// of a dead link. The natural inbound-stream death in `runOneSession`
    /// still handles the case where the RFCOMM channel really has closed.
    ///
    /// Server-level RPC rejections (status 9, 12, …) leave the connection
    /// intact; those are per-write policy errors, not link failures, and they
    /// also reset the transport-error counter because a server reply proves
    /// the link is round-tripping.
    private func handleWriteError(_ error: Error, label: String) {
        if Self.isTransportError(error) {
            consecutiveTransportErrors += 1
            log.error("write '\(label, privacy: .public)' transport error #\(self.consecutiveTransportErrors): \(error, privacy: .public)")
            if consecutiveTransportErrors >= Self.forceReconnectAfterTransportErrors {
                log.error("persistent transport errors — forcing reconnect")
                lastWriteError = "Lost contact with the buds. Reconnecting…"
                clearWriteErrorOnReconnect = true
                connectionState = .connecting
                consecutiveTransportErrors = 0
                let conn = connection
                Task { await conn?.close() }
                return
            }
            lastWriteError = "Couldn't update \(label) — the buds didn't respond. Try again in a moment."
            return
        }
        // Server reply received → link is fine, reset the transport counter.
        consecutiveTransportErrors = 0
        log.error("write '\(label, privacy: .public)' server error: \(error, privacy: .public)")
        lastWriteError = Self.friendlyWriteError(label: label, error: error)
    }

    /// Returns true for errors that indicate the underlying RFCOMM link is
    /// broken: raw transport write failures from IOBluetooth and the RPC-layer
    /// `.transportClosed` that fires when the inbound stream ends.
    private static func isTransportError(_ error: Error) -> Bool {
        if let rpc = error as? RpcError, case .transportClosed = rpc { return true }
        return (error as NSError).domain == "RFCOMMTransport"
    }

    // MARK: - Live session driver

    /// Drives the connection lifetime for the whole popover-open window:
    /// open → fetch initial snapshot → subscribe → if the stream drops, retry
    /// with exponential backoff. Cancellation (popoverClosed) breaks out
    /// immediately at any await point.
    private func runLiveSession(generation: UUID, explicitlyConnect: Bool = false) async {
        guard selection.accepts(generation), !Task.isCancelled else { return }
        if let pending = pendingClose {
            await pending.value
            guard selection.accepts(generation), !Task.isCancelled else { return }
            pendingClose = nil
        }

        // Fresh-connect attempts share a budget; once we've actually had a
        // snapshot in the popover the budget resets so a healthy session can
        // recover from intermittent drops indefinitely.
        var consecutiveFailures = 0
        let maxFailuresBeforeGivingUp = 5
        var lastError: Error?
        // True after background mode exhausts its fast-retry budget. We stop
        // showing "Connecting…" on every attempt (which looks broken) and instead
        // leave the error state visible while slow-retrying in the background.
        var suppressConnectingState = false

        var connectOnce = explicitlyConnect
        while !Task.isCancelled && selection.accepts(generation) {
            refreshPairedDevices()
            guard selection.accepts(generation), !Task.isCancelled else { return }
            if !connectOnce && !nativeConnected {
                connectionState = .idle
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            if !suppressConnectingState {
                connectionState = .connecting
            }
            log.info("session: attempt \(consecutiveFailures + 1) (failures so far: \(consecutiveFailures))")

            let authorizeConnection = connectOnce
            connectOnce = false
            let (gotSnapshot, err) = await runOneSession(explicitlyConnect: authorizeConnection)
            guard selection.accepts(generation), !Task.isCancelled else { return }
            await teardownConnection()
            guard selection.accepts(generation), !Task.isCancelled else { return }
            snapshot = nil
            if connectionState == .connected { connectionState = .connecting }
            if Task.isCancelled { return }

            lastError = err ?? lastError

            if gotSnapshot {
                log.info("session: ended after publishing snapshot — error: \(err.map { String(describing: $0) } ?? "none", privacy: .public)")
                consecutiveFailures = 0
                suppressConnectingState = false
            } else {
                consecutiveFailures += 1
                log.error("session: failed before snapshot (attempt \(consecutiveFailures)) — \(err.map { String(describing: $0) } ?? "unknown", privacy: .public)")
                if consecutiveFailures >= maxFailuresBeforeGivingUp {
                    let message = lastError.map { String(describing: $0) }
                        ?? "Could not connect after \(maxFailuresBeforeGivingUp) attempts"
                    // Keep retrying in the background without a perpetual
                    // connecting spinner while the buds are unavailable.
                    connectionState = .error(message)
                    suppressConnectingState = true
                    consecutiveFailures = 4
                }
            }

            // Backoff: 1s, 2s, 4s, 8s, 10s cap. After a successful drop the
            // failure counter is 0 so we start at 1s again, which is what we want.
            let shift = min(consecutiveFailures, 4)
            let backoffNs = min(
                UInt64(1_000_000_000) << UInt64(shift),
                UInt64(10_000_000_000)
            )
            let backoffMs = backoffNs / 1_000_000
            log.info("session: backing off \(backoffMs)ms")
            try? await Task.sleep(nanoseconds: backoffNs)
        }
    }

    /// Runs one open→subscribe cycle.
    /// Returns `(gotSnapshot, error)` where:
    ///   - `gotSnapshot == true`  → we successfully published initial data
    ///     (so the user has seen something); the session then ended (drop or
    ///     cancellation). Caller should retry without consuming the budget.
    ///   - `gotSnapshot == false` → never got data; caller decrements budget.
    private func runOneSession(explicitlyConnect: Bool) async -> (Bool, Error?) {
        if let sessionAttempt { return await sessionAttempt(explicitlyConnect) }
        let conn: BudsConnection
        do {
            guard let device = MaestroChannelOpener.pairedBuds().first(where: { $0.addressString == selectedDeviceID }) else {
                throw BudsConnection.ConnectError.noPairedBuds
            }
            conn = try await BudsConnection.open(device: device, explicitlyConnect: explicitlyConnect)
        } catch {
            return (false, error)
        }
        if Task.isCancelled { await conn.close(); return (false, nil) }
        self.connection = conn
        if let id = conn.device.addressString, lastKnown?.deviceID != id {
            lastKnown = BudsDisplayState.load(deviceID: id, defaults: defaults)
        }

        let initialRuntime = try? await conn.service.currentRuntimeInfo()
        guard !Task.isCancelled, self.connection === conn else { return (false, nil) }
        guard let rt = initialRuntime else {
            return (false, LiveSessionError.noRuntime)
        }

        let snap = BudsSnapshot(
            model: conn.model,
            leftBatteryKnown: rt.batteryInfo.left.state != .unknown,
            rightBatteryKnown: rt.batteryInfo.right.state != .unknown,
            updatedAt: Date(),
            leftBattery: rt.batteryInfo.left.level,
            leftCharging: rt.batteryInfo.left.state == .batteryCharging,
            rightBattery: rt.batteryInfo.right.level,
            rightCharging: rt.batteryInfo.right.state == .batteryCharging,
            caseBattery: rt.batteryInfo.case.level,
            caseChargingKnown: rt.batteryInfo.case.state != .unknown,
            caseCharging: rt.batteryInfo.case.state == .batteryCharging,
            leftInCase: rt.placement.leftBudInCase,
            rightInCase: rt.placement.rightBudInCase,
            anc: .unknown,
            deviceName: conn.device.name ?? "Pixel Buds",
            supportsAdaptiveAnc: conn.model.supportsAdaptiveAnc,
            canRingBuds: conn.gfps != nil,
            // A bud in the case is definitively not in an ear. Otherwise we
            // start as .unknown — the OOBE stream will supply the first event.
            leftInEar:  rt.placement.leftBudInCase  ? .outOfEar : .unknown,
            rightInEar: rt.placement.rightBudInCase ? .outOfEar : .unknown
        )
        self.snapshot = snap
        self.connectionState = .connected
        log.info("session: connected — device=\(snap.deviceName, privacy: .public) anc=\(String(describing: snap.anc), privacy: .public) inCase=\(snap.bothInCase)")
        // If a previous write triggered a forced reconnect, clear the
        // "Reconnecting…" banner now that we're back online.
        if clearWriteErrorOnReconnect {
            clearWriteErrorOnReconnect = false
            lastWriteError = nil
        }
        // Fresh session — any prior transport-error streak is irrelevant now.
        consecutiveTransportErrors = 0

        // Codec probe: synchronous CoreAudio read, but run in a Task so we
        // don't block the session setup path. Updates the snapshot once when
        // the result arrives. Cached implicitly — codec doesn't change mid-session
        // unless the OS switches profiles (e.g. A2DP → HFP on a call), which
        // would also trigger a new session and a fresh probe.
        let deviceName = snap.deviceName
        Task { [weak self] in
            let codec = CodecProbe.label(forDeviceNamed: deviceName)
            await MainActor.run {
                guard self?.connection === conn, var s = self?.snapshot else { return }
                s.activeCodec = codec
                self?.snapshot = s
            }
        }

        // GFPS observer: if the secondary channel dies mid-session (e.g. the
        // buds drop it on case re-seat), hide the Ring control so the user
        // doesn't hit a broken button. We attach this *outside* the main
        // task group below because GFPS going down should NOT end the Maestro
        // session — the rest of the app keeps working.
        if let gfps = conn.gfps {
            Task { [weak self] in
                for await id in gfps.modelIDs {
                    guard let self, self.connection === conn else { return }
                    self.patchSnapshot {
                        $0.reportedModelID = id
                        $0.model = DeviceArtwork.functionalModel(reported: id, fallback: $0.model)
                        $0.supportsAdaptiveAnc = $0.model.supportsAdaptiveAnc
                    }
                }
            }
            Task { [weak self] in
                for await state in gfps.ringing.states {
                    guard let self, self.connection === conn, var snapshot = self.snapshot else { return }
                    snapshot.ringingComponents = state
                    if state == nil { snapshot.canRingBuds = false }
                    self.snapshot = snapshot
                }
            }
            Task { [weak self] in
                await gfps.whenClosed()
                await MainActor.run {
                    guard let self, self.connection === conn else { return }
                    self.markRingUnavailable()
                }

            }
        }

        // NOTE: SubscribeToOobeActions (on-head/off-head events) is intentionally
        // NOT subscribed here. Testing revealed that sending this RPC causes the
        // Pixel Buds Pro firmware to stop emitting updates on the runtime and
        // settings streams, freezing the UI silently. The method exists in
        // MaestroService for future use when firmware compatibility improves.

        // Two mandatory streams that drive the session lifetime:
        // - runtime info (battery / placement)
        // - settings changes (so toggles reflect the authoritative device state)
        // If either ends or throws, the session is treated as dropped and the
        // outer runLiveSession loop reconnects with exponential backoff.
        //
        // A third task is a liveness heartbeat. Optional hydration is finite
        // and must not end the session when its last read completes.
        do {
            try await withThrowingTaskGroup(of: Bool.self) { group in
                group.addTask { [conn] in
                    let stream = try await conn.service.subscribeRuntimeInfo()
                    for try await update in stream {
                        if Task.isCancelled { return true }
                        await MainActor.run { if self.connection === conn { self.applyRuntimeUpdate(update) } }
                    }
                    return true
                }
                group.addTask { [conn] in
                    let stream = try await conn.service.subscribeToSettingsChanges()
                    for try await update in stream {
                        if Task.isCancelled { return true }
                        await MainActor.run { if self.connection === conn { self.applySettingsUpdate(update) } }
                    }
                    return true
                }
                group.addTask { [conn] in
                    // Liveness heartbeat. When multipoint focus moves to another
                    // device (the phone), the RFCOMM link goes half-dead: the
                    // subscription streams stop delivering but never *end*, so
                    // without an active probe the session would look "connected"
                    // forever. A lightweight unary every 15s detects this. Brief
                    // radio underruns get a bounded grace period; a closed link,
                    // write timeout, or persistent failures still rebuild the session.
                    //
                    // It MUST be a unary, NOT a runtime re-subscribe: the firmware
                    // permits only one SubscribeRuntimeInfo per channel, so issuing
                    // a second one terminates the primary runtime stream — which is
                    // exactly what the old 30s poll did, silently forcing a full
                    // reconnect every interval. GetSoftwareInfo is cheap, always
                    // implemented, and round-trips on the live channel.
                    var heartbeat = SessionHeartbeat()
                    while !Task.isCancelled {
                        try await Task.sleep(for: .seconds(15))
                        if Task.isCancelled { return true }
                        try await heartbeat.check { _ = try await conn.service.getSoftwareInfo() }
                        if heartbeat.consecutiveFailures > 0 {
                            log.info("heartbeat: tolerating transient underrun \(heartbeat.consecutiveFailures)/\(SessionHeartbeat.transientFailureLimit)")
                        }
                    }
                    return true
                }
                group.addTask { [conn] in
                    await self.refreshNilSettings(for: conn)
                    return false
                }
                // Only stream completion or heartbeat failure ends the session.
                while let endsSession = try await group.next() {
                    if endsSession { break }
                }
                group.cancelAll()
            }
            return (true, nil)
        } catch {
            return (true, error)
        }
    }

    private func teardownConnection() async {
        snapshot = nil
        let conn = connection
        connection = nil
        await conn?.close()
    }

    private enum LiveSessionError: Error, CustomStringConvertible {
        case noRuntime
        var description: String {
            switch self {
            case .noRuntime: return "Connected but the buds did not report runtime info."
            }
        }
    }

    /// The device pushes a `SettingValue` whenever a setting it considers
    /// canonical changes (including our own writes echoed back). The oneof
    /// case tells us which field is current; we patch that field in the
    /// snapshot. If a write is rejected, the device pushes the old value
    /// and our optimistic UI snaps back to reality.
    private func applySettingsUpdate(_ value: MaestroPw_SettingValue) {
        guard var s = snapshot, let kind = value.valueOneof else { return }
        switch kind {
        case .currentAncrState(let state):
            s.anc = state
        case .speechDetection(let enabled):
            s.conversationDetection = enabled
        case .multipointEnable(let enabled):
            s.multipoint = enabled
        case .gestureEnable(let enabled):
            s.touchControls = enabled
        case .gestureControl(let gc):
            s.gestureControl = gc
        case .ancrGestureLoop(let loop):
            s.ancGestureLoop = loop
        case .ohdEnable(let enabled):
            s.onHeadDetection = enabled
        case .volumeEqEnable(let enabled):
            s.volumeEqEnabled = enabled
        case .currentUserEq(let bands):
            s.eq = bands
        case .volumeAsymmetry(let raw):
            s.volumeAsymmetry = raw
        case .sumToMono(let enabled):
            s.monoAudio = enabled
        case .volumeExposureNotifications(let enabled):
            s.volumeExposureNotifications = enabled
        case .ottsMode(let raw):
            s.ottsMode = raw != 0
        default:
            // We don't surface other settings in the snapshot yet.
            return
        }
        s.updatedAt = Date()
        snapshot = s
    }

    private func applyRuntimeUpdate(_ rt: MaestroPw_RuntimeInfo) {
        guard var s = snapshot else { return }
        let wasBothInCase = s.bothInCase
        s.updatedAt = Date()
        if rt.hasBatteryInfo {
            s.leftBatteryKnown = rt.batteryInfo.left.state != .unknown
            s.rightBatteryKnown = rt.batteryInfo.right.state != .unknown
            s.leftBattery = rt.batteryInfo.left.level
            s.leftCharging = rt.batteryInfo.left.state == .batteryCharging
            s.rightBattery = rt.batteryInfo.right.level
            s.rightCharging = rt.batteryInfo.right.state == .batteryCharging
            s.caseBattery = rt.batteryInfo.case.level
            s.caseChargingKnown = rt.batteryInfo.case.state != .unknown
            s.caseCharging = rt.batteryInfo.case.state == .batteryCharging
        }
        if rt.hasPlacement {
            s.leftInCase = rt.placement.leftBudInCase
            s.rightInCase = rt.placement.rightBudInCase
            // Placement is authoritative: docked buds are never in an ear,
            // regardless of what OOBE events may have said before.
            if rt.placement.leftBudInCase  { s.leftInEar  = .outOfEar }
            if rt.placement.rightBudInCase { s.rightInEar = .outOfEar }
        }
        snapshot = s
        // If we connected while both buds were docked the firmware rejected
        // most settings reads with status 9, and the snapshot got published
        // with nil fields ("almost all gray"). Once a bud comes back out, the
        // firmware will answer those reads — but the subscription stream only
        // pushes settings on *change*, so we have to re-issue the reads
        // ourselves. One-shot, only for fields that are still missing.
        if wasBothInCase, !s.bothInCase {
            Task { [weak self] in await self?.refreshNilSettings() }
        }
    }

    /// Re-reads each setting whose snapshot value is still `nil` (or, for
    /// non-optional fields like ANC, still the sentinel `.unknown`). Called
    /// when placement transitions from "both buds docked" back to "at least
    /// one out", because that's the moment the firmware starts answering
    /// reads it previously rejected with status 9. We patch successes into
    /// the snapshot incrementally so partial recovery still helps the UI;
    /// failed reads stay nil and the next placement change will try again.
    /// Reads are sequential for the same reason the initial connect path
    /// is sequential: the buds dislike bursts of parallel RPCs.
    private let settingsRefresh = SettingsRefreshCoordinator<BudsConnection>()

    private func refreshNilSettings(for expected: BudsConnection? = nil) async {
        guard let connection, expected == nil || expected === connection else { return }
        await settingsRefresh.refresh(session: connection, isCurrent: { self.connection === connection }) {
            await self.readMissingSettings(connection: connection)
        }
    }

    private func readMissingSettings(connection: BudsConnection) async {
        let svc = connection.service
        func current() -> Bool { !Task.isCancelled && self.connection === connection }
        if current(), snapshot?.anc == .unknown,
           let v = try? await svc.getAncState(), current(), snapshot?.anc == .unknown {
            patchSnapshot { $0.anc = v }
        }
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.conversationDetection, read: { try await svc.getSpeechDetection() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.multipoint, read: { try await svc.getMultipointEnabled() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.touchControls, read: { try await svc.getGestureEnabled() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.gestureControl, read: { try await svc.getGestureControl() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.ancGestureLoop, read: { try await svc.getAncrGestureLoop() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.onHeadDetection, read: { try await svc.getOnHeadDetection() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.volumeEqEnabled, read: { try await svc.getVolumeEqEnabled() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.eq, read: { try await svc.getCurrentUserEq() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.volumeAsymmetry, read: { try await svc.getVolumeAsymmetry() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.monoAudio, read: { try await svc.getSumToMono() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.volumeExposureNotifications, read: { try await svc.getVolumeExposureNotifications() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        guard current() else { return }
        await SnapshotHydration.fillMissing(\.ottsMode, read: { try await svc.getOttsMode() },
            current: { current() ? self.snapshot : nil }, publish: { self.snapshot = $0 })
        if current(), snapshot?.deviceInfo == nil,
           let sw = try? await svc.getSoftwareInfo(),
           current(), let hw = try? await svc.getHardwareInfo(), current(), snapshot?.deviceInfo == nil {
            let info = DeviceInfo(
                firmwareLeft: sw.firmware.left.versionString,
                firmwareRight: sw.firmware.right.versionString,
                firmwareCase: sw.firmware.case.versionString,
                serialLeft: hw.serialNumber.left,
                serialRight: hw.serialNumber.right,
                serialCase: hw.serialNumber.case
            )
            patchSnapshot { $0.deviceInfo = info }
        }
    }

    private func patchSnapshot(_ mutate: (inout BudsSnapshot) -> Void) {
        guard var s = snapshot else { return }
        mutate(&s)
        s.updatedAt = Date()
        snapshot = s
    }

    /// Applies a single OOBE proximity-sensor edge event to the snapshot.
    /// Only the four head-detection cases are handled; all others are ignored.
    private func applyOobeAction(_ action: MaestroPw_OobeAction) {
        guard var s = snapshot else { return }
        switch action {
        case .leftOnHead:   s.leftInEar  = .inEar
        case .leftOffHead:  s.leftInEar  = .outOfEar
        case .rightOnHead:  s.rightInEar = .inEar
        case .rightOffHead: s.rightInEar = .outOfEar
        default: return
        }
        s.updatedAt = Date()
        snapshot = s
    }
}
