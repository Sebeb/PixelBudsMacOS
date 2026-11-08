import AppKit
import Combine
import IOBluetooth
import BluetoothIO
import KeyboardShortcuts
import HeadphoneCore
import OSLog
import SwiftUI

private let log = Logger(subsystem: "com.kshmlg.PixelBudsBar", category: "bt-watch")

extension Notification.Name {
    /// Posted by the popover (or anywhere else in the UI) to ask the
    /// AppDelegate to open the settings window. Using a notification keeps
    /// SwiftUI views decoupled from the concrete delegate type.
    static let openPixelBudsSettings = Notification.Name("openPixelBudsSettings")
}

/// Owns device monitoring, the native status popup, artwork, and settings.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    let model = BudsViewModel(waitForProviders: true, bluetoothAllowed: false,
                              authorizationAllowed: { BluetoothAuthorization.current() == .allowed })
    let bluetoothAccess = BluetoothAccess()
    let loginItem = LoginItemManager()
    let extensionHost = ExtensionHost()
    let outputSpectrum = OutputSpectrumMonitor()
    private let lowBatteryNotifier = LowBatteryNotifier()
    private lazy var updater = UpdaterController()
    private var raycastBridge: RaycastBridge?

    @Published var statusImage = NSImage(size: NSSize(width: 18, height: 22))
    @Published var statusDescription = "Headphones"
    @Published private(set) var statusIsInserted = true
    var dismissPopup: (() -> Void)?
    private var menuBarController: NativeMenuBarController?
    private var statusAppearance = NSAppearance(named: .aqua)!
    private var cancellables: Set<AnyCancellable> = []
    private var batteryVisibility = StatusBatteryVisibility()
    private var batteryHideTask: Task<Void, Never>?
    private var batteryHideScheduledAt: TimeInterval?

    /// Retains the IOBluetooth baseband-connect subscription. When the buds
    /// re-establish their ACL link (e.g. multipoint focus handed back from the
    /// phone), this fires and we rebuild the provider session immediately
    /// instead of waiting on the blind backoff loop in BudsViewModel.
    private var budsConnectNotification: IOBluetoothUserNotification?

    /// Settings window is created lazily on first open and reused afterwards.
    private var settingsWindow: NSWindow?
    /// True while the settings window has acquired the model's connection.
    /// Prevents double-acquire on re-open and double-release on close.
    private var settingsHoldsConnection = false

    func applicationWillTerminate(_ notification: Notification) {
        menuBarController?.invalidate()
        outputSpectrum.stop()
        raycastBridge?.stop()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Sparkle needs an installed app bundle; constructing test delegates must not start it.
        _ = updater
        StatusDisplay.migrateAutohide()
        NSApp.setActivationPolicy(.accessory)

        NSApp.mainMenu = makeMainMenu()

        refreshStatusItem()
        menuBarController = NativeMenuBarController(delegate: self)
        observeModel()

        // A permanent ticket keeps battery alerts and device state current
        // independently of visible windows.
        Task {
            await extensionHost.start(model: model)
        }

        let bridge = RaycastBridge(model: model)
        do {
            try bridge.start()
            raycastBridge = bridge
        } catch {
            NSLog("Raycast bridge failed: %@", error.localizedDescription)
        }

        model.$selection.combineLatest(model.$pairedDevices)
            .map { RaycastExtensionSync.supportsAdaptive(selectedID: $0.0.deviceID, devices: $0.1) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { RaycastExtensionSync.shared.update(supportsAdaptive: $0) }
            .store(in: &cancellables)

        model.bluetoothAuthorizationLost = { [weak self] in self?.bluetoothAccess.refresh() }
        bluetoothAccess.changed = { [weak self] allowed in
            guard let self else { return }
            self.model.setBluetoothAllowed(allowed)
            self.refreshStatusItem()
            if allowed { self.observeBluetoothReconnects() }
            else { self.budsConnectNotification?.unregister(); self.budsConnectNotification = nil }
        }
        bluetoothAccess.refresh()

        // Register the system-wide hotkey for "ring both buds". The handler
        // only fires when the user has configured a combination in Settings;
        // until then KeyboardShortcuts ignores it silently.
        KeyboardShortcuts.onKeyUp(for: .ringBuds) { [weak self] in
            guard let self else { return }
            // Shortcuts use the same live Find availability as the popup.
            guard self.model.snapshot?.canRingBuds == true else { return }
            self.model.ringBuds(.both)
        }

        KeyboardShortcuts.onKeyUp(for: .cycleNoiseMode) { [weak self] in
            guard let self else { return }
            self.model.cycleNoiseMode(showFeedback: self.menuBarController?.isPopupVisible != true)
        }
        let directNoiseShortcuts: [(KeyboardShortcuts.Name, NoiseShortcut.Target)] = [
            (.noiseControlOff, .off), (.ambientMode, .ambient), (.noiseCancellationOn, .noiseCancellation)
        ]
        for (name, target) in directNoiseShortcuts {
            KeyboardShortcuts.onKeyUp(for: name) { [weak self] in
                guard let self else { return }
                self.model.selectNoiseMode(target, showFeedback: self.menuBarController?.isPopupVisible != true)
            }
        }
        model.$shortcutNoiseMode.sink { [weak self] mode in
            if let mode { self?.menuBarController?.showNoiseHUD(mode) }
            else { self?.menuBarController?.dismissNoiseHUD() }
        }.store(in: &cancellables)

        NotificationCenter.default.addObserver(
            forName: .openPixelBudsSettings,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Defer presentation until the SwiftUI button action has returned
            // before closing its popover and changing activation policy.
            Task { @MainActor in self?.openSettings() }
        }

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in
                [StatusDisplay.batteryKey, StatusDisplay.noiseKey,
                 StatusDisplay.autohideKey, StatusDisplay.hideDisconnectedKey]
                    .map { UserDefaults.standard.object(forKey: $0) as? AnyHashable }
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshStatusItem() }
            .store(in: &cancellables)

    }

    func applicationDidBecomeActive(_ notification: Notification) { bluetoothAccess.refresh() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        menuBarController?.restoreStatusItem()
        openSettings()
        return true
    }

    // MARK: - Setup

    func setStatusInserted(_ inserted: Bool) {
        // Status refreshes can repeat the same requested insertion policy.
        guard statusIsInserted != inserted else { return }
        statusIsInserted = inserted
    }

    func setStatusAppearance(_ colorScheme: ColorScheme) {
        let name: NSAppearance.Name = colorScheme == .dark ? .darkAqua : .aqua
        // Appearance updates can repeat while status artwork is replaced.
        guard statusAppearance.name != name else { return }
        statusAppearance = NSAppearance(named: name)!
        refreshStatusItem()
    }

    private func observeModel() {
        Publishers
            .CombineLatest4(model.$snapshot, model.$connectionState, model.$lastKnown, model.$pairedDevices)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _, _ in self?.refreshStatusItem() }
            .store(in: &cancellables)

        // Funnel each new snapshot into the low-battery notifier. Distinct
        // values only, so a noisy stream of identical snapshots doesn't
        // matter, the notifier already has hysteresis but skipping the
        // re-evaluation entirely is cheaper.
        model.$snapshot
            .compactMap { $0 }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snap in
                self?.lowBatteryNotifier.process(snapshot: snap)
            }
            .store(in: &cancellables)
    }

    /// Subscribe to system-wide Bluetooth baseband connect events. IOBluetooth
    /// delivers these on the registering thread's run loop, we register from
    /// the main run loop here, so `budsBasebandConnected` is invoked on main.
    private func observeBluetoothReconnects() {
        guard budsConnectNotification == nil, BluetoothAuthorization.current() == .allowed else { return }
        budsConnectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(budsBasebandConnected(_:device:))
        )
    }

    /// Fires whenever *any* Bluetooth device establishes a baseband connection.
    /// Newly connected supported devices become selected. When that selection is unhealthy, force a
    /// fresh provider session. A baseband (re)connect after a multipoint handoff
    /// almost always means our RFCOMM control channel went stale, so this is the
    /// moment to rebuild it, and it un-wedges the case where the backoff loop
    /// has been failing to re-acquire the channel while the phone held primary.
    @objc private func budsBasebandConnected(
        _ notification: IOBluetoothUserNotification,
        device: IOBluetoothDevice
    ) {
        guard BluetoothAuthorization.current() == .allowed else { bluetoothAccess.refresh(); return }
        guard let deviceID = device.addressString else { return }
        model.deviceDidConnect(deviceID)
        guard deviceID == model.selectedDeviceID else { return }
        // Only intervene when we're idle or wedged in an error. We must NOT
        // interrupt an in-progress connect (`.connecting`), that includes the
        // very first connect at launch, which races this notification, nor a
        // healthy `.connected` session (its own stream-drop handling covers
        // blips). Forcing a reconnect mid-open would cancel the in-flight open
        // and churn for nothing.
        switch model.connectionState {
        case .connecting, .connected:
            return
        case .idle, .error:
            log.info("buds baseband connected while \(String(describing: self.model.connectionState)), restarting provider session")
            model.forceReconnect()
        }
    }

    // MARK: - Status item rendering

    private func refreshStatusItem() {
        let connected = model.connectionState == .connected
        let display = model.lastKnown
        let components = connected ? model.snapshot?.neutral.map {
            StatusDisplay.components(snapshot: $0, resourcesURL: model.snapshot?.resourcesURL,
                variant: DeviceArtwork.resolved(profile: $0.profile, reported: $0.artworkVariantID,
                    selected: model.effectiveArtworkSelection, resourcesURL: model.selectedResourcesURL)?.variant)
        } ?? [] : []
        let preferredMode = StatusBatteryMode(rawValue: UserDefaults.standard.string(forKey: StatusDisplay.batteryKey) ?? "") ?? StatusDisplay.defaultBatteryMode
        let now = ProcessInfo.processInfo.systemUptime
        let autohide = StatusAutohideMode(rawValue: UserDefaults.standard.string(forKey: StatusDisplay.autohideKey) ?? "") ?? .off
        batteryVisibility.update(connected: connected, deviceID: model.selectedDeviceID,
                                 components: Set(components.map(\.label)), now: now)
        let hasLowBattery = components.contains { StatusDisplay.warns(level: $0.level) }
        let showDeviceIcons = batteryVisibility.showsDeviceIcons(autohide: autohide, hasLowBattery: hasLowBattery, now: now)
        let mode = batteryVisibility.mode(preferred: preferredMode, autohide: autohide,
                                          hasLowBattery: hasLowBattery, now: now)
        let needsHideTimer = autohide == .batteryAndDeviceIcons
            || (autohide == .batteryIndicators && preferredMode != .hidden)
        scheduleBatteryHide(at: needsHideTimer ? batteryVisibility.revealUntil : nil, now: now)
        let symbols = UserDefaults.standard.object(forKey: StatusDisplay.noiseKey) as? Bool ?? true
        let noiseIsCurrent = connected && NoiseControlIcon.assetName(for: display?.anc) != nil
        let noiseIsDimmed = StatusDisplay.noiseIsDimmed(snapshot: model.snapshot)
        setStatusInserted(bluetoothAccess.state != .allowed || (!StatusDisplay.shouldHide(
            enabled: UserDefaults.standard.bool(forKey: StatusDisplay.hideDisconnectedKey), connection: model.connectionState,
            nativeConnected: model.nativeConnected)
            && (showDeviceIcons || (symbols && noiseIsCurrent))))
        if !statusIsInserted { dismissPopup?() }
        statusAppearance.performAsCurrentDrawingAppearance {
            statusImage = StatusDisplay.image(components: components, mode: mode,
                                      noiseState: display?.anc, showNoiseIcon: symbols,
                                      noiseIsCurrent: noiseIsCurrent, showDeviceIcons: showDeviceIcons,
                                      noiseIsDimmed: noiseIsDimmed, permissionRequired: bluetoothAccess.needsPermission)
        }
        var description = model.snapshot?.deviceName ?? model.lastKnown?.deviceName ?? "Headphones"
        if model.nativeConnected && !connected {
            description += ", syncing"
        } else {
            switch model.connectionState {
            case .idle: description += ", disconnected"
            case .connecting: description += ", connecting"
            case .error(let error): description += ", " + error
            case .connected: break
            }
        }
        description += components.map { ", \($0.label) \($0.level)%" }.joined()
        if bluetoothAccess.needsPermission { description += ", Bluetooth permission required" }
        statusDescription = description
    }

    private func scheduleBatteryHide(at deadline: TimeInterval?, now: TimeInterval) {
        let upcoming = deadline.flatMap { $0 > now ? $0 : nil }
        guard upcoming != batteryHideScheduledAt else { return }
        batteryHideTask?.cancel()
        batteryHideScheduledAt = upcoming
        batteryHideTask = nil
        guard let upcoming else { return }
        batteryHideTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(upcoming - now)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.batteryHideScheduledAt = nil
            self?.batteryHideTask = nil
            self?.refreshStatusItem()
        }
    }

    func checkForUpdates() {
        updater.checkForUpdates()
    }

    func makeMainMenu() -> NSMenu {
        let menu = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        applicationMenu.addItem(settingsItem)
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(withTitle: "Quit Pixel Buds Bar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        applicationItem.submenu = applicationMenu
        menu.addItem(applicationItem)
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        menu.addItem(fileItem)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        menu.addItem(editItem)
        let developerItem = NSMenuItem()
        let developerMenu = NSMenu(title: "Developer")
        let catalogItem = NSMenuItem(title: "Device Catalog…", action: #selector(menuOpenCatalog), keyEquivalent: "")
        catalogItem.target = self
        developerMenu.addItem(catalogItem)
        developerItem.submenu = developerMenu
        menu.addItem(developerItem)
        return menu
    }

    @objc private func menuOpenCatalog() { extensionHost.showCatalog() }

    @objc private func menuOpenSettings() {
        openSettings()
    }

    // MARK: - Settings window

    /// Open (or refocus) the settings window. Holds a connection ticket while
    /// the window is visible so the popover closing afterwards doesn't churn
    /// the RFCOMM channel.
    func openSettings() {
        if settingsWindow == nil {
            let contentSize = NSSize(width: 600, height: 520)
            let controller = SettingsTabController()
            controller.tabStyle = .toolbar
            controller.selectionChanged = { [weak self] tab in
                if tab != .audio { self?.outputSpectrum.stop() }
            }
            for tab in SettingsTab.allCases {
                let pane = NSHostingController(rootView: SettingsView(model: model, loginItem: loginItem, extensionHost: extensionHost, bluetoothAccess: bluetoothAccess, tab: tab, spectrumMonitor: outputSpectrum))
                pane.sizingOptions = []
                pane.preferredContentSize = contentSize
                pane.title = tab.title
                let item = NSTabViewItem(viewController: pane)
                item.label = tab.title
                item.image = NSImage(systemSymbolName: tab.icon, accessibilityDescription: tab.title)
                controller.addTabViewItem(item)
            }

            // Use native window chrome with a fixed settings layout.
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: contentSize),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.contentViewController = controller
            // Attaching the hosting controller can replace the initial rect
            // with its unconstrained fitting size before the pane lays out.
            window.contentMinSize = contentSize
            window.contentMaxSize = contentSize
            window.setContentSize(contentSize)
            window.collectionBehavior = .fullScreenNone
            window.toolbarStyle = .preference
            window.toolbar?.displayMode = .iconAndLabel
            window.title = SettingsTab.general.title
            window.isReleasedWhenClosed = false
            window.delegate = self
            settingsWindow = window
        }
        // Acquire BEFORE popover closes so we don't drop count to 0 in the
        // middle of switching surfaces.
        if !settingsHoldsConnection {
            model.acquireConnection()
            settingsHoldsConnection = true
        }
        dismissPopup?()
        // Accessory apps don't bring windows to front via .activate alone;
        // temporarily switch to .regular so the OS treats the settings window
        // as a real app window. We flip back to .accessory on close.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        // Bounce to the main actor since the protocol method is nonisolated.
        Task { @MainActor in
            guard let window = notification.object as? NSWindow,
                  window == self.settingsWindow else { return }
            self.outputSpectrum.stop()
            if self.settingsHoldsConnection {
                self.model.releaseConnection()
                self.settingsHoldsConnection = false
            }
            // Revert to menu-bar-only mode now that no window is visible.
            NSApp.setActivationPolicy(.accessory)
        }
    }

}

@MainActor
private final class SettingsTabController: NSTabViewController {
    var selectionChanged: ((SettingsTab?) -> Void)?
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        view.window?.title = tabViewItem?.label ?? SettingsTab.general.title
        selectionChanged?(SettingsTab.allCases.first { $0.title == tabViewItem?.label })
    }
}
