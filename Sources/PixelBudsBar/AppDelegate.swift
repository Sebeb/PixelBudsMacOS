import AppKit
import Combine
import IOBluetooth
import KeyboardShortcuts
import MaestroIOBluetooth
import OSLog
import SwiftUI

private let log = Logger(subsystem: "com.kshmlg.PixelBudsBar", category: "bt-watch")

extension Notification.Name {
    /// Posted by the popover (or anywhere else in the UI) to ask the
    /// AppDelegate to open the settings window. Using a notification keeps
    /// SwiftUI views decoupled from the concrete delegate type.
    static let openPixelBudsSettings = Notification.Name("openPixelBudsSettings")
}

/// Owns the menu-bar UI: NSStatusItem with our custom icon + battery %,
/// plus an arrowless panel that hosts BudsPopoverView. The model state is observed
/// via Combine so the status item label tracks @Published changes.
///
/// We use NSStatusItem instead of SwiftUI's MenuBarExtra because MenuBarExtra
/// doesn't expose programmatic control over its popover — we need that to
/// auto-open on first launch so the user discovers the icon.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = BudsViewModel()
    let loginItem = LoginItemManager()
    private let lowBatteryNotifier = LowBatteryNotifier()
    private let updater = UpdaterController()
    private var raycastBridge: RaycastBridge?

    private var statusItem: NSStatusItem!
    private let popover = StatusPopup()
    private var cancellables: Set<AnyCancellable> = []
    private var batteryVisibility = StatusBatteryVisibility()
    private var batteryHideTask: Task<Void, Never>?
    private var batteryHideScheduledAt: TimeInterval?

    /// Retains the IOBluetooth baseband-connect subscription. When the buds
    /// re-establish their ACL link (e.g. multipoint focus handed back from the
    /// phone), this fires and we rebuild the Maestro session immediately
    /// instead of waiting on the blind backoff loop in BudsViewModel.
    private var budsConnectNotification: IOBluetoothUserNotification?

    /// Settings window is created lazily on first open and reused afterwards.
    private var settingsWindow: NSWindow?
    private weak var contextRingItem: NSMenuItem?
    /// True while the settings window has acquired the model's connection.
    /// Prevents double-acquire on re-open and double-release on close.
    private var settingsHoldsConnection = false

    /// Toggleable from Settings → Application. When true (the default) we
    /// pop the popover every time the app launches, so the latest battery
    /// and connection state are visible without clicking. False starts the
    /// app silent — the icon is there, but nothing pops.
    static let autoOpenOnLaunchKey = "pixelBudsBar.autoOpenOnLaunch"

    func applicationWillTerminate(_ notification: Notification) {
        raycastBridge?.stop()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        StatusDisplay.migrateAutohide()
        NSApp.setActivationPolicy(.accessory)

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
        NSApp.mainMenu = menu

        configureStatusItem()
        configurePopover()
        observeModel()

        // A permanent ticket keeps battery alerts and device state current
        // independently of visible windows.
        model.bootstrapBackgroundMonitoring()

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

        observeBluetoothReconnects()

        // Register the system-wide hotkey for "ring both buds". The handler
        // only fires when the user has configured a combination in Settings;
        // until then KeyboardShortcuts ignores it silently.
        KeyboardShortcuts.onKeyUp(for: .ringBuds) { [weak self] in
            guard let self else { return }
            // Only attempt the ring if the GFPS channel actually opened —
            // otherwise we'd just produce a confusing write error in the UI.
            guard self.model.snapshot?.canRingBuds == true else { return }
            self.model.ringBuds(.both)
        }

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
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshStatusItem() }
            .store(in: &cancellables)

        // The status item needs its first layout before its screen position
        // can anchor the launch popup.
        let defaults = UserDefaults.standard
        let autoOpenAllowed = defaults.object(forKey: Self.autoOpenOnLaunchKey) as? Bool ?? true
        if autoOpenAllowed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self else { return }
                NSApp.activate(ignoringOtherApps: true)
                self.showPopover()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    // MARK: - Setup

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.action = #selector(handleStatusItemClick(_:))
        button.target = self
        // Left = popover, right = NSMenu. We intentionally don't set
        // `statusItem.menu` directly because that hijacks the left-click too;
        // dispatching on both events and branching on `currentEvent.type`
        // keeps left-click behavior unchanged.
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.publisher(for: \.effectiveAppearance)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshStatusItem() }
            .store(in: &cancellables)
        refreshStatusItem()
    }

    private func configurePopover() {
        let hosting = NSHostingController(rootView: BudsPopoverView(model: model))
        // Error banners can change the panel's height while it is open.
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
    }

    private func observeModel() {
        Publishers
            .CombineLatest3(model.$snapshot, model.$connectionState, model.$lastKnown)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in self?.refreshStatusItem() }
            .store(in: &cancellables)

        // Funnel each new snapshot into the low-battery notifier. Distinct
        // values only, so a noisy stream of identical snapshots doesn't
        // matter — the notifier already has hysteresis but skipping the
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
    /// delivers these on the registering thread's run loop — we register from
    /// the main run loop here, so `budsBasebandConnected` is invoked on main.
    private func observeBluetoothReconnects() {
        budsConnectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(budsBasebandConnected(_:device:))
        )
    }

    /// Fires whenever *any* Bluetooth device establishes a baseband connection.
    /// We filter to our Pixel Buds and, when we're not already healthy, force a
    /// fresh Maestro session. A baseband (re)connect after a multipoint handoff
    /// almost always means our RFCOMM control channel went stale, so this is the
    /// moment to rebuild it — and it un-wedges the case where the backoff loop
    /// has been failing to re-acquire the channel while the phone held primary.
    @objc private func budsBasebandConnected(
        _ notification: IOBluetoothUserNotification,
        device: IOBluetoothDevice
    ) {
        model.refreshPairedDevices()
        guard device.addressString == model.selectedDeviceID else { return }
        // Only intervene when we're idle or wedged in an error. We must NOT
        // interrupt an in-progress connect (`.connecting`) — that includes the
        // very first connect at launch, which races this notification — nor a
        // healthy `.connected` session (its own stream-drop handling covers
        // blips). Forcing a reconnect mid-open would cancel the in-flight open
        // and churn for nothing.
        switch model.connectionState {
        case .connecting, .connected:
            return
        case .idle, .error:
            log.info("buds baseband connected while \(String(describing: self.model.connectionState)) — forcing Maestro reconnect")
            model.forceReconnect()
        }
    }

    // MARK: - Status item rendering

    private func refreshStatusItem() {
        if let item = contextRingItem {
            let updated = makeRingMenuItem()
            if item.title != updated.title || item.isEnabled != updated.isEnabled {
                item.title = updated.title
                item.action = updated.action
                item.submenu = updated.submenu
                item.isEnabled = updated.isEnabled
            }
        }
        guard let button = statusItem?.button else { return }
        let connected = model.connectionState == .connected
        let display = model.lastKnown
        let artwork = DeviceArtwork.resolved(reported: display?.reportedModelID,
                                             selected: display?.selectedArtworkID, model: display?.model ?? .unknown)
        let components = StatusDisplay.components(
            left: display?.leftBattery, leftKnown: display?.leftBattery != nil,
            right: display?.rightBattery, rightKnown: display?.rightBattery != nil,
            caseLevel: display?.caseBattery, caseKnown: display?.caseBattery != nil, model: display?.model ?? .unknown,
            artwork: artwork,
            leftAvailable: connected && model.snapshot?.leftBatteryKnown == true,
            rightAvailable: connected && model.snapshot?.rightBatteryKnown == true,
            caseAvailable: connected && model.snapshot?.caseChargingKnown == true
        )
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
        let noiseIsCurrent = connected && NoiseControlIcon.assetName(for: model.snapshot?.anc) != nil
        statusItem.isVisible = !StatusDisplay.shouldHide(
            enabled: UserDefaults.standard.bool(forKey: StatusDisplay.hideDisconnectedKey), connection: model.connectionState)
            && (showDeviceIcons || (symbols && noiseIsCurrent))
        if !statusItem.isVisible { popover.performClose(nil) }
        button.effectiveAppearance.performAsCurrentDrawingAppearance {
            button.image = statusItem.isVisible
                ? StatusDisplay.image(components: components, mode: mode,
                                      noiseState: display?.anc, showNoiseIcon: symbols,
                                      noiseIsCurrent: noiseIsCurrent, showDeviceIcons: showDeviceIcons)
                : nil
        }
        button.title = ""
        var description = "Pixel Buds"
        switch model.connectionState {
        case .idle: description += ", disconnected"
        case .connecting: description += ", connecting"
        case .error(let error): description += ", " + error
        case .connected: break
        }
        description += components.map { ", \($0.label) \($0.level)%" }.joined()
        button.toolTip = description
        button.setAccessibilityLabel(description)
        // AppKit lays out variable-length status items after their image changes.
        DispatchQueue.main.async { [weak self] in self?.popover.updatePosition() }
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

    // MARK: - Popover lifecycle

    @objc private func handleStatusItemClick(_ sender: Any?) {
        // `currentEvent` is set by AppKit to the event that fired the action,
        // so we can tell apart left vs. right click without subclassing the
        // status bar button.
        if NSApp.currentEvent?.type == .rightMouseUp {
            popover.performClose(nil)
            showContextMenu()
            return
        }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard statusItem?.isVisible == true, let button = statusItem?.button else { return }
        model.refreshWhenPopoverOpens()
        popover.show(relativeTo: button)
    }

    /// Builds and displays the right-click NSMenu next to the status item.
    /// We construct it fresh each time so item enablement (Ring) reflects the
    /// current snapshot without needing a validator selector.
    private func showContextMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false

        let ringItem = makeRingMenuItem()
        contextRingItem = ringItem
        menu.addItem(ringItem)

        let reconnectItem = NSMenuItem(
            title: "Reconnect",
            action: #selector(menuReconnect),
            keyEquivalent: ""
        )
        reconnectItem.target = self
        menu.addItem(reconnectItem)

        menu.addItem(.separator())

        let checkUpdatesItem = NSMenuItem(
            title: "Check for Updates…",
            action: #selector(menuCheckForUpdates),
            keyEquivalent: ""
        )
        checkUpdatesItem.target = self
        menu.addItem(checkUpdatesItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit Pixel Buds Bar",
            action: #selector(menuQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        // Attach + pop + detach: setting `statusItem.menu = nil` after the
        // user dismisses the menu means the next left-click still opens the
        // popover (otherwise AppKit would re-show this menu).
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
        contextRingItem = nil
    }

    @objc private func menuCheckForUpdates() {
        updater.checkForUpdates()
    }

    func makeRingMenuItem() -> NSMenuItem {
        Self.makeRingMenuItem(canRing: model.snapshot?.canRingBuds == true,
                              components: model.snapshot?.ringingComponents, target: self)
    }

    static func makeRingMenuItem(canRing: Bool, components: UInt8?, target: AnyObject?) -> NSMenuItem {
        let ringing = canRing && (components ?? 0) != 0
        let item = NSMenuItem(title: ringing ? "Stop ringing" : "Ring", action: ringing ? #selector(menuStopRinging) : nil, keyEquivalent: "")
        item.target = target
        item.isEnabled = canRing
        if !ringing {
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            for (title, ringTarget) in [("Ring both", GFPSChannel.RingTarget.both), ("Ring left", .left), ("Ring right", .right)] {
                let choice = NSMenuItem(title: title, action: #selector(menuRingDevice(_:)), keyEquivalent: "")
                choice.target = target
                choice.tag = Int(ringTarget.rawValue)
                choice.isEnabled = item.isEnabled
                submenu.addItem(choice)
            }
            item.submenu = submenu
        }
        return item
    }

    @objc private func menuRingDevice(_ sender: NSMenuItem) {
        guard model.snapshot?.canRingBuds == true, let target = GFPSChannel.RingTarget(rawValue: UInt8(sender.tag)) else { return }
        model.ringBuds(target)
    }

    @objc private func menuStopRinging() {
        model.ringBuds(.stop)
    }

    @objc private func menuReconnect() {
        model.forceReconnect()
    }

    @objc private func menuOpenSettings() {
        openSettings()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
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
            for tab in SettingsTab.allCases {
                let pane = NSHostingController(rootView: SettingsView(model: model, loginItem: loginItem, tab: tab))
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
        popover.performClose(nil)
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
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        view.window?.title = tabViewItem?.label ?? SettingsTab.general.title
    }
}
