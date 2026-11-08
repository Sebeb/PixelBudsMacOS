import Foundation
import OSLog
import SwiftUI
import HeadphoneCore
import ExtensionProtocol
import BluetoothIO

private let log = Logger(subsystem: "com.kshmlg.PixelBudsBar", category: "session")

@MainActor
final class BudsViewModel: ObservableObject {
    enum ConnectionState: Equatable { case idle, connecting, connected, error(String) }
    struct BudsSnapshot: Equatable {
        var neutral: DeviceSnapshot? = nil
        var resourcesURL: URL? = nil
        var model: PresentationModel = .unknown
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
        var anc: NoiseMode
        var deviceName: String
        var supportsAdaptiveAnc: Bool
        var multipoint: Bool?
        var canRingBuds: Bool = false
        var ringingComponents: UInt8?
        var activeCodec: String?
        /// Providers report wearing state independently of component placement.
        var leftInEar: InEarState = .unknown
        var rightInEar: InEarState = .unknown

        var bothInCase: Bool {
            if let neutral {
                let ids = neutral.profile.components.filter { [.left, .right, .headset].contains($0.role) }.map(\.id)
                let listeners = neutral.components.filter { ids.contains($0.id) }
                return !listeners.isEmpty && listeners.count == ids.count && listeners.allSatisfy { $0.placement == .docked }
            }
            return leftInCase && rightInCase
        }
    }

    enum InEarState: Equatable { case unknown, inEar, outOfEar }

    @Published private(set) var connectionState: ConnectionState = .idle {
        didSet { if connectionState != .connected { snapshot = nil } }
    }
    @Published private(set) var lastKnown: BudsDisplayState?
    @Published private(set) var snapshot: BudsSnapshot? {
        didSet {
            retainDisplayState()
            updateNoiseControlQueue()
            if snapshot?.bothInCase == true { shortcutNoiseFeedback.cancel() }
            shortcutNoiseFeedback.update(snapshot?.neutral)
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
                shortcutNoiseFeedback.cancel()
                shortcutNoiseMode = nil
            }
        }
    }
    /// Tracks the previous session's teardown so a fast reopen waits for the
    /// old RFCOMM channel to actually release before trying to open a new one.
    private var pendingClose: Task<Void, Never>?
    private var openingProviderID: String?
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
    private let inventory: @MainActor () -> [DeviceIdentity]
    private let sessionOpen: (DeviceIdentity, InstalledProvider, String, Bool) async throws -> (BudsConnection, DeviceSnapshot)
    private(set) var providers: [InstalledProvider] = []
    private var providerRegistryLoaded = false
    private var observedConnectedDeviceIDs: Set<String>?
    private var providersBeingChanged: Set<String> = []
    private let authorizationAllowed: () -> Bool
    var bluetoothAuthorizationLost: (() -> Void)?
    private var bluetoothAllowed: Bool
    private let waitForProviders: Bool
    func replaceProviders(_ providers: [InstalledProvider]) {
        providersBeingChanged.removeAll()
        providerRegistryLoaded = true
        let current = connection?.provider
        self.providers = providers
        refreshPairedDevices()
        let unchanged = current.map { current in providers.contains {
            $0.manifest.id == current.manifest.id && $0.manifest.version == current.manifest.version && $0.executableURL == current.executableURL
        } } == true
        if consumerCount > 0 && !unchanged { forceReconnect() }
    }
    func prepareProviderChange(_ id: String) async {
        providersBeingChanged.insert(id)
        guard connection?.provider.manifest.id == id || openingProviderID == id else { return }
        selection.invalidate()
        let oldTask = liveTask
        oldTask?.cancel(); liveTask = nil
        let connection = self.connection
        self.connection = nil
        let prior = pendingClose
        let closing = Task {
            await prior?.value
            await oldTask?.value
            await connection?.close()
        }
        pendingClose = closing
        await closing.value
        connectionState = .idle
    }
    private let sessionAttempt: ((Bool) async -> (Bool, Error?))?

    static func discoverPairedDevices() -> [PairedBuds] {
        BluetoothInventory.pairedDevices().map { device in
            PairedBuds(id: device.id, name: device.name, model: .unknown,
                       connected: BluetoothInventory.isConnected(device.id))
        }
    }

    init(defaults: UserDefaults = .standard,
         waitForProviders: Bool = false,
         bluetoothAllowed: Bool = true,
         authorizationAllowed: @escaping () -> Bool = { true },
         discoverDevices: @escaping @MainActor () -> [PairedBuds] = BudsViewModel.discoverPairedDevices,
         sessionAttempt: ((Bool) async -> (Bool, Error?))? = nil,
         inventory: @escaping @MainActor () -> [DeviceIdentity] = BluetoothInventory.pairedDevices,
         sessionOpen: @escaping (DeviceIdentity, InstalledProvider, String, Bool) async throws -> (BudsConnection, DeviceSnapshot) = {
             try await BudsConnection.open(device: $0, provider: $1, modelID: $2, explicitlyConnect: $3)
         }) {
        self.authorizationAllowed = authorizationAllowed
        self.bluetoothAllowed = bluetoothAllowed
        self.defaults = defaults
        self.waitForProviders = waitForProviders
        self.discoverDevices = discoverDevices
        self.sessionAttempt = sessionAttempt
        self.inventory = inventory
        self.sessionOpen = sessionOpen
        let devices = waitForProviders || !bluetoothAllowed ? [] : discoverDevices()
        pairedDevices = devices
        if !waitForProviders && bluetoothAllowed {
            observedConnectedDeviceIDs = Set(devices.filter(\.connected).map(\.id))
        }
        selection = DeviceSelection(devices: devices, savedID: defaults.string(forKey: DeviceSelection.defaultsKey))
        if !bluetoothAllowed { selection.select(defaults.string(forKey: DeviceSelection.defaultsKey)) }
        defaults.removeObject(forKey: Self.backgroundMonitoringKey)
        loadSelectedDisplay()
    }

    var selectedDeviceID: String? { selection.deviceID }
    var nativeConnected: Bool { bluetoothAllowed && pairedDevices.first { $0.id == selectedDeviceID }?.connected == true }
    private var providerChangeBlocksSelection: Bool {
        guard let profileID = pairedDevices.first(where: { $0.id == selectedDeviceID })?.model.id else { return false }
        return providers.contains { providersBeingChanged.contains($0.manifest.id) && $0.manifest.models.contains { $0.id == profileID } }
    }

    func setBluetoothAllowed(_ allowed: Bool) {
        guard bluetoothAllowed != allowed else { return }
        bluetoothAllowed = allowed
        if allowed {
            refreshPairedDevices()
            forceReconnect()
        } else {
            // Keep selection/history: an inaccessible inventory is not an unpaired device.
            selection.invalidate()
            let oldTask = liveTask; liveTask = nil; oldTask?.cancel()
            let oldConnection = connection; connection = nil
            let prior = pendingClose
            pendingClose = Task {
                await prior?.value
                await oldTask?.value
                await oldConnection?.close()
            }
            snapshot = nil
            connectionState = .idle
        }
    }

    private func hasBluetoothAccess() -> Bool {
        guard bluetoothAllowed else { return false }
        guard authorizationAllowed() else {
            // Pause before notifying the owner so its synchronous callback cannot reenter teardown.
            setBluetoothAllowed(false)
            bluetoothAuthorizationLost?()
            return false
        }
        return true
    }

    func refreshPairedDevices() {
        refreshPairedDevices(connectedDeviceID: nil)
    }

    func deviceDidConnect(_ id: String) {
        refreshPairedDevices(connectedDeviceID: id)
    }

    private func refreshPairedDevices(connectedDeviceID: String?) {
        guard hasBluetoothAccess() else { return }
        guard !waitForProviders || providerRegistryLoaded else { return }
        let inventory = providers.isEmpty ? [] : inventory()
        let paired = discoverDevices()
        guard hasBluetoothAccess() else { return }
        let devices = paired.compactMap { paired -> PairedBuds? in
            guard providerRegistryLoaded else { return paired }
            guard let identity = inventory.first(where: { $0.id == paired.id }),
                  let match = providers.compactMap({ provider in provider.manifest.matchingRules.first { $0.matches(identity) }.flatMap { rule in provider.manifest.models.first { $0.id == rule.modelID } } }).first else { return nil }
            return PairedBuds(id: paired.id, name: paired.name, model: PresentationModel(profile: match), connected: paired.connected)
        }
        let connectedIDs = Set(paired.filter(\.connected).map(\.id))
        // Track native edges, so catalog reloads and manual choices cannot look like reconnects.
        let newlyConnectedIDs = connectedIDs.subtracting(observedConnectedDeviceIDs ?? connectedIDs)
        observedConnectedDeviceIDs = connectedIDs
        if devices != pairedDevices { pairedDevices = devices }
        let newlyConnected = devices.filter { $0.connected && newlyConnectedIDs.contains($0.id) }
        if let device = devices.first(where: { $0.id == connectedDeviceID && $0.connected }) ?? newlyConnected.first {
            changeTarget(device.id)
            return
        }
        let savedID = defaults.string(forKey: DeviceSelection.defaultsKey)
        if providerRegistryLoaded, let savedID, savedID != selectedDeviceID, devices.contains(where: { $0.id == savedID }) {
            changeTarget(savedID, persistSelection: false)
            return
        }
        guard !pairedDevices.contains(where: { $0.id == selectedDeviceID }) else { return }
        let savedDeviceStillPaired = savedID.map { saved in paired.contains { $0.id == saved } } ?? false
        changeTarget(DeviceSelection(devices: pairedDevices, savedID: savedID).deviceID,
                     persistSelection: !savedDeviceStillPaired)
    }

    func selectDevice(_ id: String) {
        guard pairedDevices.contains(where: { $0.id == id }) else { return }
        changeTarget(id)
    }

    private func changeTarget(_ id: String?, persistSelection: Bool = true) {
        if persistSelection { defaults.set(id, forKey: DeviceSelection.defaultsKey) }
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
            ?? BudsDisplayState(deviceID: id, deviceName: device?.name ?? "Headphones", model: device?.model ?? .unknown)
        if let device {
            display.deviceName = device.name
            if device.model != .unknown { display.model = device.model }
        }
        lastKnown = display
    }

    private func retainDisplayState() {
        guard let s = snapshot, let id = connection?.device.id else { return }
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

    var selectedCatalogProfile: ModelProfile? {
        guard let profile = snapshot?.neutral?.profile ?? lastKnown?.neutral?.profile else { return nil }
        return providers.lazy.flatMap { $0.manifest.models }.first { $0.id == profile.id }
    }
    var selectedResourcesURL: URL? {
        guard let profile = snapshot?.neutral?.profile ?? lastKnown?.neutral?.profile else { return nil }
        return providers.first { $0.manifest.models.contains { $0.id == profile.id } }?.resourcesURL
    }
    var deviceArtworks: [String: DeviceArtwork] {
        Dictionary(uniqueKeysWithValues: pairedDevices.compactMap { device in
            let display = lastKnown?.deviceID == device.id ? lastKnown : BudsDisplayState.load(deviceID: device.id, defaults: defaults)
            guard let profile = display?.neutral?.profile,
                  let provider = providers.first(where: { $0.manifest.models.contains { $0.id == profile.id } }),
                  let artwork = DeviceArtwork.resolved(profile: profile,
                    reported: display?.neutral?.artworkVariantID ?? display?.reportedModelID.map(String.init),
                    selected: display?.selectedVariantID ?? display?.selectedArtworkID.map(String.init), resourcesURL: provider.resourcesURL) else { return nil }
            return (device.id, artwork)
        })
    }
    var appearanceChoices: [DeviceArtwork] {
        (snapshot?.neutral?.profile ?? lastKnown?.neutral?.profile)?.artworkVariants.map {
            DeviceArtwork(variant: $0, resourcesURL: selectedResourcesURL)
        } ?? []
    }
    var effectiveArtworkSelection: String? {
        let selected = lastKnown?.selectedVariantID ?? lastKnown?.selectedArtworkID.map(String.init)
        return appearanceChoices.contains { $0.id == selected } ? selected : nil
    }
    func selectArtwork(_ id: String?) {
        guard var display = lastKnown else { return }
        display.selectedVariantID = id
        display.selectedArtworkID = nil
        lastKnown = display
        display.save(defaults: defaults)
    }

    private var popoverRefresh = PopoverRefreshOwnership()
    func refreshWhenPopoverOpens() {
        guard let connection else { return }
        Task { _ = try? await connection.command(.refresh(featureIDs: [])) }
    }
    var menuBarBatteryPercent: Int32? {
        snapshot.flatMap { s in [s.leftBatteryKnown ? s.leftBattery : nil, s.rightBatteryKnown ? s.rightBattery : nil].compactMap { $0 }.min() }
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
        guard hasBluetoothAccess(), consumerCount == 1, liveTask == nil, selectedDeviceID != nil, !providerChangeBlocksSelection else { return }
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
        guard hasBluetoothAccess(), !providerChangeBlocksSelection else { return }
        guard consumerCount > 0 else {
            log.info("forceReconnect: ignored, no active consumer")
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

    @Published private(set) var shortcutNoiseMode: NoiseMode?
    private lazy var shortcutNoiseFeedback = NoiseShortcutFeedback { [weak self] in
        self?.shortcutNoiseMode = $0
    }

    func cycleNoiseMode(showFeedback: Bool = true) {
        guard connectionState == .connected, let state = snapshot?.neutral,
              let mode = NoiseShortcut.next(in: state, pending: pendingAnc, bothInCase: snapshot?.bothInCase != false) else { return }
        performNoiseShortcut(mode, showFeedback: showFeedback)
    }

    func selectNoiseMode(_ target: NoiseShortcut.Target, showFeedback: Bool = true) {
        guard connectionState == .connected, let state = snapshot?.neutral,
              let mode = NoiseShortcut.mode(for: target, in: state, bothInCase: snapshot?.bothInCase != false) else { return }
        performNoiseShortcut(mode, showFeedback: showFeedback)
    }

    private func performNoiseShortcut(_ mode: NoiseMode, showFeedback: Bool) {
        shortcutNoiseFeedback.cancel()
        if showFeedback { shortcutNoiseFeedback.begin(mode) }
        noiseControlQueue.select(mode)
    }

    @Published private(set) var pendingAnc: NoiseMode?
    private lazy var noiseControlQueue = NoiseControlQueue<BudsConnection>(
        write: { [weak self] connection, mode in
            guard self?.connection === connection else { throw CancellationError() }
            guard let self else { throw CancellationError() }
            let revision = self.snapshot?.neutral?.revision ?? 0
            let feedbackToken = self.shortcutNoiseFeedback.target == mode ? self.shortcutNoiseFeedback.token : nil
            let result = try await self.sendOperation(.set(featureID: CommonFeature.noiseControl, value: .choice(mode.id)))
            if let feedbackToken {
                self.shortcutNoiseFeedback.completed(result, token: feedbackToken, context: connection.context,
                    revision: revision, snapshot: self.snapshot?.neutral)
            }
        }, selectionChanged: { [weak self] in self?.pendingAnc = $0 },
        succeeded: { [weak self] _ in self?.lastWriteError = nil },
        failed: { [weak self] in
            self?.shortcutNoiseFeedback.cancel()
            self?.lastWriteError = String(describing: $0)
        })
    private func updateNoiseControlQueue() {
        guard let connection, let snapshot else { noiseControlQueue.reset(); return }
        noiseControlQueue.update(session: connection, bothInCase: snapshot.bothInCase)
    }
    func setAnc(_ mode: NoiseMode) {
        guard connectionState == .connected,
              snapshot?.neutral?.profile.features.first(where: { $0.id == CommonFeature.noiseControl })?.choices.contains(where: { $0.id == mode.id }) == true else { return }
        shortcutNoiseFeedback.cancel()
        noiseControlQueue.select(mode)
    }
    func setFeature(_ descriptor: FeatureDescriptor, value: FeatureValue, context displayedContext: SessionContext? = nil) {
        guard let context = displayedContext ?? snapshot?.neutral?.context,
              snapshot?.neutral?.context == context else { return }
        Task { [weak self] in
            // A queued editor callback still belongs to the device that displayed it.
            guard let self, self.snapshot?.neutral?.context == context else { return }
            do { _ = try await self.dispatch(.set(featureID: descriptor.id, value: value)) }
            catch {
                guard self.snapshot?.neutral?.context == context else { return }
                self.lastWriteError = String(describing: error)
            }
        }
    }
    /// Every live caller uses this gate. Cached state cannot authorize a command.
    @discardableResult
    func dispatch(_ operation: DeviceOperation, deadline: Date = Date().addingTimeInterval(10)) async throws -> CommandResult {
        if case .set(let id, .choice(let choice)) = operation, id == CommonFeature.noiseControl {
            guard connectionState == .connected,
                  let mode = snapshot?.neutral?.profile.features.first(where: { $0.id == id })?.noiseModes.first(where: { $0.id == choice }) else {
                throw ProviderCommandError(description: "Noise mode is unavailable")
            }
            shortcutNoiseFeedback.cancel()
            try await noiseControlQueue.selectAndWait(NoiseMode(id: mode.id, name: mode.name, category: mode.category), deadline: deadline)
            return CommandResult(status: .confirmed)
        }
        return try await sendOperation(operation, deadline: deadline)
    }
    private func sendOperation(_ operation: DeviceOperation, deadline: Date = Date().addingTimeInterval(10)) async throws -> CommandResult {
        guard connectionState == .connected, let connection, let state = snapshot?.neutral,
              state.context == connection.context else { throw ProviderCommandError(description: "Device is not connected") }
        if case .set(let id, _) = operation {
            guard let descriptor = state.profile.features.first(where: { $0.id == id }), descriptor.verification != .unsupported, descriptor.access != .readOnly,
                  let feature = state.features.first(where: { $0.id == id }), feature.availability == .ready else {
                throw ProviderCommandError(description: "Setting is unavailable")
            }
        }
        if case .find(let ids, _) = operation {
            let supported = state.profile.features.first { $0.id == CommonFeature.find }?.componentIDs ?? []
            guard !ids.isEmpty, Set(ids).isSubset(of: Set(supported)),
                  state.features.first(where: { $0.id == CommonFeature.find })?.availability == .ready else {
                throw ProviderCommandError(description: "Find is unavailable")
            }
        }
        let token = selection.choiceToken
        let result = try await connection.command(operation, deadline: deadline)
        guard self.connection === connection, selection.acceptsChoice(token) else { throw IPCError.staleSession }
        lastWriteError = nil
        return result
    }
    func findComponents(_ ids: [String], active: Bool) {
        Task { [weak self] in
            do { _ = try await self?.dispatch(.find(componentIDs: ids, active: active)) }
            catch { self?.lastWriteError = String(describing: error) }
        }
    }
    private func findIDs(_ target: FindTarget) -> [String] {
        guard let profile = snapshot?.neutral?.profile else { return [] }
        let ids = profile.features.first { $0.id == CommonFeature.find }?.componentIDs ?? []
        if target == .both || target == .stop { return ids }
        return profile.components.filter { ids.contains($0.id) && $0.role == (target == .left ? .left : .right) }.map(\.id)
    }
    func ringBuds(_ target: FindTarget) { findComponents(findIDs(target), active: target != .stop) }
    func performRaycastCommand(_ command: RaycastCommand, deadline: Date) async throws {
        try requireBluetoothAccessForCommand()
        let choice = selection.choiceToken
        if command.isRing, connectionState != .connected { throw ProviderCommandError(description: "Device is not connected. Find was not queued.") }
        acquireConnection()
        defer { releaseConnection() }
        while connectionState != .connected {
            try requireBluetoothAccessForCommand()
            guard selection.acceptsChoice(choice) else { throw ProviderCommandError(description: "The selected device changed. Run the command again.") }
            guard Date() < deadline else { throw ProviderCommandError(description: "Device did not connect in time. Try again when connected.") }
            try await Task.sleep(for: .milliseconds(100))
        }
        try requireBluetoothAccessForCommand()
        guard selection.acceptsChoice(choice) else { throw ProviderCommandError(description: "The selected device changed. Run the command again.") }
        if command.isRing {
            let ids = findIDs(command == .ringLeft ? .left : command == .ringRight ? .right : .both)
            _ = try await dispatch(.find(componentIDs: ids, active: command != .stopRinging), deadline: deadline)
        } else {
            guard let profile = snapshot?.neutral?.profile,
                  let mode = Self.noiseModeID(for: command, profile: profile) else {
                throw ProviderCommandError(description: "This noise-control mode is unavailable for the selected device.")
            }
            _ = try await dispatch(.set(featureID: CommonFeature.noiseControl, value: .choice(mode)), deadline: deadline)
        }
    }
    private func requireBluetoothAccessForCommand() throws {
        guard hasBluetoothAccess() else {
            throw ProviderCommandError(description: "Bluetooth access is unavailable. Open Pixel Buds Bar to review Bluetooth permission.")
        }
    }
    static func noiseModeID(for command: RaycastCommand, profile: ModelProfile) -> String? {
        guard !command.isRing else { return nil }
        let category = command == .noiseCancellation ? "cancellation" : command == .transparency ? "transparency" : command == .adaptive ? "adaptive" : "off"
        return profile.features.first { $0.id == CommonFeature.noiseControl }?.noiseModes.first { $0.category == category }?.id
    }
    func clearWriteError() { lastWriteError = nil }
    static func friendlyWriteError(label: String, error: Error) -> String { "Could not set \(label): \(error)" }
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
                log.info("session: ended after publishing snapshot, error: \(err.map { String(describing: $0) } ?? "none", privacy: .public)")
                consecutiveFailures = 0
                suppressConnectingState = false
            } else {
                consecutiveFailures += 1
                log.error("session: failed before snapshot (attempt \(consecutiveFailures)), \(err.map { String(describing: $0) } ?? "unknown", privacy: .public)")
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
    private func runOneSession(explicitlyConnect: Bool) async -> (Bool, Error?) {
        guard hasBluetoothAccess() else { return (false, nil) }
        if let sessionAttempt { return await sessionAttempt(explicitlyConnect) }
        let generation = selection.generation
        guard let id = selectedDeviceID,
              let device = inventory().first(where: { $0.id == id }),
              let provider = providers.first(where: { $0.manifest.matchingRules.contains { $0.matches(device) } }),
              !providersBeingChanged.contains(provider.manifest.id),
              let rule = provider.manifest.matchingRules.first(where: { $0.matches(device) }) else {
            return (false, ProviderCommandError(description: "No installed extension supports this device"))
        }
        openingProviderID = provider.manifest.id
        defer { if selection.accepts(generation) || openingProviderID == provider.manifest.id { openingProviderID = nil } }
        var opened: BudsConnection?
        do {
            let (connection, initial) = try await sessionOpen(device, provider, rule.modelID, explicitlyConnect)
            opened = connection
            guard selection.accepts(generation), !Task.isCancelled else { await connection.close(); return (false, nil) }
            self.connection = connection
            apply(initial, connection: connection)
            connectionState = .connected
            for try await event in connection.process.peer.events {
                guard self.connection === connection, selection.accepts(generation), !Task.isCancelled else { break }
                guard event.context == connection.context else { continue }
                if event.method == WireMethod.snapshot {
                    apply(try event.decode(DeviceSnapshot.self), connection: connection)
                } else if event.method == WireMethod.sessionStatus {
                    let status = try event.decode(SessionStatus.self)
                    if status.state == .failed || status.state == .closed {
                        throw ProviderCommandError(description: status.reason ?? "Extension session ended")
                    }
                }
            }
            await connection.close()
            return (true, nil)
        } catch {
            await opened?.close()
            return (opened != nil, error)
        }
    }
    private func teardownConnection() async {
        let connection = self.connection
        self.connection = nil; snapshot = nil
        await connection?.close()
    }
    private func apply(_ value: DeviceSnapshot, connection: BudsConnection) {
        guard self.connection === connection, value.context == connection.context,
              value.revision >= (snapshot?.neutral?.revision ?? 0) else { return }
        func component(_ role: ComponentRole) -> ComponentState? {
            guard let descriptor = value.profile.components.first(where: { $0.role == role }) else { return nil }
            return value.components.first { $0.id == descriptor.id }
        }
        let left = component(.left) ?? component(.headset)
        let right = component(.right), caseUnit = component(.caseUnit)
        let feature = value.features.first { $0.id == CommonFeature.noiseControl }
        let modes = value.profile.features.first { $0.id == CommonFeature.noiseControl }?.noiseModes ?? []
        let mode: NoiseMode
        if case .choice(let id) = feature?.value, let descriptor = modes.first(where: { $0.id == id }) {
            mode = NoiseMode(id: id, name: descriptor.name, category: descriptor.category)
        } else { mode = .unknown }
        let old = snapshot
        var next = BudsSnapshot(neutral: value, resourcesURL: connection.provider.resourcesURL, model: PresentationModel(profile: value.profile),
            leftBatteryKnown: left?.batteryPercent != nil, rightBatteryKnown: right?.batteryPercent != nil,
            updatedAt: Date(), leftBattery: Int32(left?.batteryPercent ?? 0), leftCharging: left?.charging == true,
            rightBattery: Int32(right?.batteryPercent ?? 0), rightCharging: right?.charging == true,
            caseBattery: Int32(caseUnit?.batteryPercent ?? 0), caseChargingKnown: caseUnit?.batteryPercent != nil,
            caseCharging: caseUnit?.charging == true, leftInCase: left?.placement == .docked,
            rightInCase: right?.placement == .docked, anc: mode, deviceName: connection.device.name,
            supportsAdaptiveAnc: modes.contains { $0.category == "adaptive" },
            canRingBuds: value.features.first { $0.id == CommonFeature.find }?.availability == .ready)
        next.reportedModelID = old?.reportedModelID
        if case .choices(let ringing) = value.features.first(where: { $0.id == CommonFeature.find })?.value {
            next.ringingComponents = ringing.isEmpty ? 0 : 1
        }
        next.leftInEar = left?.wearing == true ? .inEar : left?.wearing == false ? .outOfEar : .unknown
        next.rightInEar = right?.wearing == true ? .inEar : right?.wearing == false ? .outOfEar : .unknown
        snapshot = next
        if var history = lastKnown {
            history.neutral = value
            lastKnown = history
            history.save(defaults: defaults)
        }
    }
}
