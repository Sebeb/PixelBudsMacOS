import AppKit
import Combine
import SwiftUI

private struct DismissMenuBarPopupKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var dismissMenuBarPopup: (() -> Void)? {
        get { self[DismissMenuBarPopupKey.self] }
        set { self[DismissMenuBarPopupKey.self] = newValue }
    }
}

/// Screen coordinates come from the live status button, including revealed autohide bars.
/// The gap is chrome spacing, independent of the popup's content or previous frame.
enum MenuBarPopupGeometry {
    static let gap: CGFloat = 3

    static func frame(contentSize: CGSize, button: CGRect, screen: CGRect, visible: CGRect) -> CGRect {
        let top = min(button.minY - gap, screen.maxY)
        let width = min(contentSize.width, screen.width)
        let height = min(contentSize.height, max(0, top - visible.minY))
        let x = min(max(button.midX - width / 2, screen.minX), screen.maxX - width)
        return CGRect(x: x, y: top - height, width: width, height: height)
    }
}

/// A separate panel avoids MenuBarExtra's opaque window sizing/anchoring and the
/// arrow required by public NSPopover APIs. AppKit still owns status-bar layout.
@MainActor
private final class MenuBarPopupMaterial: NSVisualEffectView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }
}

@MainActor
final class MenuBarPopupPanel: NSPanel {
    var dismissPopup: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(material effect: NSVisualEffectView.Material = .menu) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let material = MenuBarPopupMaterial()
        material.material = effect
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = 16
        material.layer?.masksToBounds = true
        material.layer?.borderWidth = 0.5
        contentView = material
        material.updateBorder()
    }

    override func cancelOperation(_ sender: Any?) { dismissPopup?() }
}

@MainActor
private final class StatusAppearanceView: NSView {
    var changed: ((NSAppearance) -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        changed?(effectiveAppearance)
    }
}

/// Owned by AppDelegate from launch until termination. Each visible popup owns
/// exactly one hosting view; releasing it on dismissal balances SwiftUI lifetime
/// callbacks. Monitors exist only while that popup is visible.
@MainActor
final class NativeMenuBarController: NSObject {
    private weak var delegate: AppDelegate?
    private let item: NSStatusItem
    private let panel: MenuBarPopupPanel
    private let noisePanel: MenuBarPopupPanel
    private var noiseHost: NSHostingView<AnyView>?
    private var noiseHideTask: Task<Void, Never>?
    var isPopupVisible: Bool { panel.isVisible }
    var isNoiseHUDVisible: Bool { noisePanel.isVisible }
    private var subscriptions = Set<AnyCancellable>()
    private var visibilityObservation: NSKeyValueObservation?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var hostingView: NSHostingView<AnyView>?
    private var contentSize = CGSize.zero
    private var applyingVisibility = false
    private var userRemoved = false
    private var popupGeneration = 0
    private let makeContent: () -> AnyView

    init(delegate: AppDelegate, statusItem: NSStatusItem? = nil, panel: MenuBarPopupPanel? = nil,
         bluetoothAccess: BluetoothAccess? = nil, noisePanel: MenuBarPopupPanel? = nil,
         makeContent: (() -> AnyView)? = nil) {
        self.delegate = delegate
        self.panel = panel ?? MenuBarPopupPanel()
        self.noisePanel = noisePanel ?? MenuBarPopupPanel(material: .hudWindow)
        self.makeContent = makeContent ?? { [weak delegate] in
            guard let delegate else { return AnyView(EmptyView()) }
            return AnyView(BudsPopoverView(model: delegate.model, bluetoothAccess: delegate.bluetoothAccess,
                                           checkForUpdates: delegate.checkForUpdates))
        }
        item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        if statusItem == nil { item.autosaveName = "PixelBudsBar" }
        item.behavior = [.removalAllowed]
        self.panel.setAccessibilityLabel("Headphones")
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopup)
            button.imagePosition = .imageOnly
            button.postsFrameChangedNotifications = true
            let appearance = StatusAppearanceView(frame: .zero)
            appearance.changed = { [weak delegate] value in
                let dark = value.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                delegate?.setStatusAppearance(dark ? .dark : .light)
            }
            button.addSubview(appearance)
            appearance.changed?(button.effectiveAppearance)
        }
        delegate.$statusImage.combineLatest(delegate.$statusDescription)
            .sink { [weak self] image, description in
                self?.item.button?.image = image
                self?.item.button?.toolTip = description
                self?.item.button?.setAccessibilityLabel(description)
                // The menu bar exports a proxy item whose AXTitle and AXHelp
                // use these attributes rather than the image-only button title.
                self?.item.button?.setAccessibilityTitle(description)
                self?.item.button?.setAccessibilityHelp(description)
                DispatchQueue.main.async { [weak self] in self?.reposition() }
            }.store(in: &subscriptions)
        delegate.$statusIsInserted.sink { [weak self] inserted in
            guard let self else { return }
            self.applyingVisibility = true
            self.item.isVisible = inserted && !self.userRemoved
            self.applyingVisibility = false
            if !inserted { self.dismiss() }
        }.store(in: &subscriptions)
        visibilityObservation = item.observe(\.isVisible, options: [.new]) { [weak self] item, _ in
            MainActor.assumeIsolated {
                guard let self, !self.applyingVisibility else { return }
                self.userRemoved = !item.isVisible
                // Removal is distinct from the delegate's requested autohide
                // policy, which must still apply when the user restores it.
                if !item.isVisible { self.dismiss() }
            }
        }
        let access = bluetoothAccess ?? delegate.bluetoothAccess
        var wasAllowed = access.state == .allowed
        access.$state.removeDuplicates().sink { [weak self] state in
            let lostPermission = wasAllowed && state != .allowed
            wasAllowed = state == .allowed
            if lostPermission { self?.restoreStatusItem() }
        }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in self?.dismiss() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.reposition() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: item.button)
            .sink { [weak self] _ in self?.reposition() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification)
            .sink { [weak self] notification in
                guard let self, notification.object as? NSWindow === self.item.button?.window else { return }
                self.reposition()
            }.store(in: &subscriptions)
        self.panel.dismissPopup = { [weak self] in self?.dismiss() }
    }

    @objc func togglePopup() {
        if panel.isVisible { dismiss(); return }
        guard let delegate, item.isVisible else { return }
        dismissNoiseHUD()
        popupGeneration += 1
        let generation = popupGeneration
        let content = makeContent()
            .environment(\.dismissMenuBarPopup, { [weak self] in self?.dismiss() })
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] size in
                // Avoid mutating the hosting frame during a SwiftUI layout pass.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.hostingView != nil, self.popupGeneration == generation else { return }
                    self.contentSize = size
                    self.reposition()
                }
            }
        let host = NSHostingView(rootView: AnyView(content))
        hostingView = host
        contentSize = host.fittingSize
        host.frame = CGRect(origin: .zero, size: contentSize)
        host.autoresizingMask = [.width, .height]
        panel.contentView?.addSubview(host)
        reposition()
        delegate.dismissPopup = { [weak self] in self?.dismiss() }
        item.button?.highlight(true)
        panel.makeKeyAndOrderFront(nil)
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.handleMouseDown(event)
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.dismiss()
        }
    }

    func handleMouseDown(_ event: NSEvent) {
        // Child popovers and SwiftUI menus must keep their owning popup alive.
        var window = event.window
        while let current = window {
            if current === panel { return }
            window = current.parent
        }
        if let button = item.button, event.window === button.window,
           button.convert(button.bounds, to: nil).contains(event.locationInWindow) { return }
        dismiss()
    }

    func showNoiseHUD(_ mode: NoiseMode, duration: Duration = .seconds(2)) {
        guard !panel.isVisible, item.isVisible else { return }
        dismissNoiseHUD()
        let content = Button { [weak self] in self?.togglePopup() } label: {
            NoiseHUDContent(mode: mode)
        }.buttonStyle(.plain)
        let host = NSHostingView(rootView: AnyView(content))
        noiseHost = host
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.autoresizingMask = [.width, .height]
        noisePanel.contentView?.addSubview(host)
        noisePanel.setAccessibilityLabel(mode.name)
        repositionNoiseHUD()
        item.button?.highlight(true)
        noisePanel.orderFrontRegardless()
        noiseHideTask = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            self?.dismissNoiseHUD()
        }
    }

    func dismissNoiseHUD() {
        noiseHideTask?.cancel()
        noiseHideTask = nil
        noisePanel.orderOut(nil)
        noiseHost?.removeFromSuperview()
        noiseHost = nil
        item.button?.highlight(panel.isVisible)
    }

    private func repositionNoiseHUD() {
        guard let host = noiseHost, let button = item.button,
              let window = button.window, let screen = window.screen else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        noisePanel.setFrame(MenuBarPopupGeometry.frame(contentSize: host.fittingSize, button: anchor,
            screen: screen.frame, visible: screen.visibleFrame), display: true)
        if let bounds = noisePanel.contentView?.bounds { host.frame = bounds }
    }

    private func reposition() {
        repositionNoiseHUD()
        guard let button = item.button, let window = button.window, let screen = window.screen,
              hostingView != nil else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        panel.setFrame(MenuBarPopupGeometry.frame(contentSize: contentSize, button: anchor,
                                                  screen: screen.frame, visible: screen.visibleFrame), display: true)
        // The material starts at zero size. Flexible autoresizing applies its
        // first growth to the host's natural size unless we normalize the frame.
        if let bounds = panel.contentView?.bounds { hostingView?.frame = bounds }
    }

    func restoreStatusItem() {
        userRemoved = false
        applyingVisibility = true
        item.isVisible = delegate?.statusIsInserted ?? false
        applyingVisibility = false
    }

    func dismiss() {
        dismissNoiseHUD()
        popupGeneration += 1
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor); self.globalMonitor = nil }
        panel.orderOut(nil)
        hostingView?.removeFromSuperview()
        hostingView = nil
        item.button?.highlight(false)
        delegate?.dismissPopup = nil
    }

    func invalidate() {
        dismiss()
        visibilityObservation = nil
        subscriptions.removeAll()
        NSStatusBar.system.removeStatusItem(item)
    }
}


struct NoiseHUDContent: View {
    let mode: NoiseMode

    var body: some View {
        HStack(spacing: 16) {
            if let image = NoiseControlIcon.image(for: mode) {
                Image(nsImage: image).resizable().frame(width: 32, height: 32)
            } else {
                Image(systemName: "waveform").font(.system(size: 30))
            }
            Text(mode.name).font(.system(size: 17, weight: .medium))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .frame(minWidth: 230, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
