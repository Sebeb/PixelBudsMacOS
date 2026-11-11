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

    static func screenPoint(quartz point: CGPoint, primaryScreen: CGRect) -> NSPoint {
        NSPoint(x: point.x, y: primaryScreen.maxY - point.y)
    }

    static func frame(contentSize: CGSize, button: CGRect, screen: CGRect, visible: CGRect,
                      gap: CGFloat = gap) -> CGRect {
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
private final class NoiseHUDGlassContent: NSView {
    private let rim = CAGradientLayer()
    private let outline = CAShapeLayer()
    private let softRim = CAShapeLayer()
    private let innerRim = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let reflection = NSColor.white.withAlphaComponent(0.28).cgColor
        rim.colors = [reflection, NSColor.clear.cgColor, NSColor.clear.cgColor, reflection]
        rim.locations = [0, 0.35, 0.65, 1]
        rim.startPoint = CGPoint(x: 0.5, y: 1)
        rim.endPoint = CGPoint(x: 0.5, y: 0)
        rim.cornerRadius = 32
        rim.masksToBounds = true
        let mask = CALayer()
        for stroke in [softRim, innerRim, outline] {
            stroke.fillColor = nil
            stroke.strokeColor = NSColor.white.cgColor
            mask.addSublayer(stroke)
        }
        softRim.lineWidth = 5
        softRim.opacity = 0.05
        innerRim.lineWidth = 2.5
        innerRim.opacity = 0.12
        outline.lineWidth = 0.75
        rim.mask = mask
        layer?.addSublayer(rim)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rim.frame = bounds
        rim.mask?.frame = rim.bounds
        let inset = outline.lineWidth / 2
        let path = CGPath(roundedRect: bounds.insetBy(dx: inset, dy: inset),
                          cornerWidth: 32 - inset, cornerHeight: 32 - inset, transform: nil)
        for stroke in [softRim, innerRim, outline] {
            stroke.frame = rim.bounds
            stroke.path = path
        }
        CATransaction.commit()
    }
}

@MainActor
final class MenuBarPopupPanel: NSPanel {
    var dismissPopup: (() -> Void)?
    let popupContent: NSView
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(material effect: NSVisualEffectView.Material = .menu) {
        if #available(macOS 26.0, *), effect == .hudWindow {
            popupContent = NoiseHUDGlassContent(frame: .zero)
        } else {
            popupContent = NSView()
        }
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = effect == .hudWindow ? .clear : .regular
            glass.cornerRadius = effect == .hudWindow ? 32 : 26
            // WindowServer's borderless-window shadow adds a dark perimeter
            // around the glass. Passive system feedback uses a light rim instead.
            if effect == .hudWindow { hasShadow = false }
            glass.contentView = popupContent
            contentView = glass
        } else {
            installLegacyMaterial(effect)
        }
    }

    private func installLegacyMaterial(_ effect: NSVisualEffectView.Material) {
        let material = MenuBarPopupMaterial()
        material.material = effect
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = effect == .hudWindow ? 32 : 16
        material.layer?.masksToBounds = true
        material.layer?.borderWidth = 0.5
        contentView = material
        material.updateBorder()
        popupContent.frame = material.bounds
        popupContent.autoresizingMask = [.width, .height]
        material.addSubview(popupContent)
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

/// A custom status view keeps selection visible for passive feedback as well as
/// custom panels. The default status button's remote menu-bar rendering can
/// ignore local selection outside system-owned menu tracking.
@MainActor
private final class PersistentStatusButton: NSButton {
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if state == .on || isHighlighted {
                let height = min(24, bounds.height)
                let rect = NSRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
                NSColor.labelColor.withAlphaComponent(0.15).setFill()
                NSBezierPath(roundedRect: rect, xRadius: height / 2, yRadius: height / 2).fill()
            }
            guard let image else { return }
            let rect = NSRect(x: (bounds.width - image.size.width) / 2,
                              y: (bounds.height - image.size.height) / 2,
                              width: image.size.width, height: image.size.height)
            let context = NSGraphicsContext.current!.cgContext
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            image.draw(in: rect)
            if image.isTemplate {
                NSColor.labelColor.setFill()
                rect.fill(using: .sourceIn)
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }
}

/// Owned by AppDelegate from launch until termination. Each visible popup owns
/// exactly one hosting view; releasing it on dismissal balances SwiftUI lifetime
/// callbacks. Monitors exist only while that popup is visible.
@MainActor
final class NativeMenuBarController: NSObject {
    private weak var delegate: AppDelegate?
    private let item: NSStatusItem
    let statusButton: NSButton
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
        statusButton = PersistentStatusButton(frame: NSRect(x: 0, y: 0, width: 30, height: NSStatusBar.system.thickness))
        super.init()
        item.view = statusButton
        item.target = self
        item.action = #selector(togglePopup)
        if statusItem == nil { item.autosaveName = "PixelBudsBar" }
        item.behavior = [.removalAllowed]
        self.panel.setAccessibilityLabel("Headphones")
        do {
            let button = statusButton
            button.target = self
            button.action = #selector(togglePopup)
            button.sendAction(on: .leftMouseDown)
            button.isBordered = false
            button.setButtonType(.toggle)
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
                guard let self else { return }
                self.statusButton.image = image
                let width = image.size.width + 12
                self.statusButton.setFrameSize(NSSize(width: width, height: NSStatusBar.system.thickness))
                self.item.length = width
                self.updateStatusSelection()
                self.statusButton.toolTip = description
                self.statusButton.setAccessibilityLabel(description)
                // The menu bar exports a proxy item whose AXTitle and AXHelp
                // use these attributes rather than the image-only button title.
                self.statusButton.setAccessibilityTitle(description)
                self.statusButton.setAccessibilityHelp(description)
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
        NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: statusButton)
            .sink { [weak self] _ in self?.reposition() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification)
            .sink { [weak self] notification in
                guard let self, notification.object as? NSWindow === self.statusButton.window else { return }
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
        panel.popupContent.addSubview(host)
        reposition()
        delegate.dismissPopup = { [weak self] in self?.dismiss() }
        panel.makeKeyAndOrderFront(nil)
        updateStatusSelection()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.handleMouseDown(event)
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.handleGlobalMouseEvent(event)
        }
    }

    func handleGlobalMouseEvent(_ event: NSEvent) {
        // A delayed global callback must use the click's position, even
        // if the pointer has already moved away from the status item.
        let point: NSPoint
        if let click = event.cgEvent, let primary = NSScreen.screens.first {
            point = MenuBarPopupGeometry.screenPoint(quartz: click.location, primaryScreen: primary.frame)
        } else {
            point = event.locationInWindow
        }
        if !statusButtonContains(point) { dismiss() }
    }

    private func statusButtonContains(_ point: NSPoint) -> Bool {
        let button = statusButton
        guard let window = button.window else { return false }
        return window.convertToScreen(button.convert(button.bounds, to: nil)).contains(point)
    }

    private func updateStatusSelection() {
        statusButton.state = panel.isVisible || noisePanel.isVisible ? .on : .off
        statusButton.needsDisplay = true
    }

    func handleMouseDown(_ event: NSEvent) {
        // Child popovers and SwiftUI menus must keep their owning popup alive.
        var window = event.window
        while let current = window {
            if current === panel { return }
            window = current.parent
        }
        let button = statusButton
        if event.window === button.window,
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
        noisePanel.popupContent.addSubview(host)
        noisePanel.setAccessibilityLabel(mode.name)
        repositionNoiseHUD()
        noisePanel.orderFrontRegardless()
        updateStatusSelection()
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
        updateStatusSelection()
    }

    private func repositionNoiseHUD() {
        let button = statusButton
        guard let host = noiseHost, let window = button.window, let screen = window.screen else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        noisePanel.setFrame(MenuBarPopupGeometry.frame(contentSize: host.fittingSize, button: anchor,
            screen: screen.frame, visible: screen.visibleFrame, gap: 15), display: true)
        host.frame = noisePanel.popupContent.bounds
    }

    private func reposition() {
        repositionNoiseHUD()
        let button = statusButton
        guard let window = button.window, let screen = window.screen, hostingView != nil else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        panel.setFrame(MenuBarPopupGeometry.frame(contentSize: contentSize, button: anchor,
                                                  screen: screen.frame, visible: screen.visibleFrame), display: true)
        // The material starts at zero size. Flexible autoresizing applies its
        // first growth to the host's natural size unless we normalize the frame.
        hostingView?.frame = panel.popupContent.bounds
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
        updateStatusSelection()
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            if let image = NoiseControlIcon.image(for: mode) {
                Image(nsImage: image).resizable().frame(width: 24, height: 24)
            } else {
                Image(systemName: "waveform").font(.system(size: 23))
            }
            Text(mode.name).font(.system(size: 13, weight: .semibold))
        }
        // The non-key HUD must keep full contrast instead of inactive button-label styling.
        .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
        .padding(.horizontal, 20)
        .frame(minWidth: 292, minHeight: 64, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
