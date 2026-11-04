import AppKit

/// A menu-like panel avoids NSPopover's arrow and presentation transition.
@MainActor
final class StatusPopup: NSObject, NSWindowDelegate {
    private let panel = PopupPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
    private weak var anchor: NSView?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var spaceObserver: NSObjectProtocol?

    var isShown: Bool { panel.isVisible }
    var contentViewController: NSViewController? {
        didSet {
            guard let contentViewController else { return }
            let container = PopupContentController(content: contentViewController)
            container.sizeChanged = { [weak self] in self?.updatePosition() }
            panel.contentViewController = container
        }
    }

    override init() {
        super.init()
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
        panel.setAccessibilityLabel("Pixel Buds")
    }

    static func frame(size: NSSize, anchor: NSRect, screen: NSRect) -> NSRect {
        let x = min(max(anchor.midX - size.width / 2, screen.minX + 4), screen.maxX - size.width - 4)
        return NSRect(x: x, y: anchor.minY - size.height - 4, width: size.width, height: size.height)
    }

    func show(relativeTo button: NSView) {
        anchor = button
        _ = contentViewController?.view
        contentViewController?.view.layoutSubtreeIfNeeded()
        guard positionPanel() else { return }
        panel.makeKeyAndOrderFront(nil)
        installDismissalMonitors()
        updateAnchorHighlight()
    }

    func updatePosition() {
        guard isShown else { return }
        if !positionPanel() { performClose(nil) }
        updateAnchorHighlight()
    }

    private func updateAnchorHighlight() {
        guard let anchor else { return }
        // Popup selection must outlive AppKit's temporary pressed highlight.
        anchor.wantsLayer = true
        anchor.layer?.cornerRadius = anchor.bounds.height / 2
        anchor.effectiveAppearance.performAsCurrentDrawingAppearance {
            anchor.layer?.backgroundColor = isShown
                ? NSColor.unemphasizedSelectedContentBackgroundColor.withAlphaComponent(0.92).cgColor : nil
        }
    }

    @discardableResult
    private func positionPanel() -> Bool {
        guard let anchor, let window = anchor.window,
              let contentViewController else { return false }
        let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        // Menu-bar managers can park hidden items outside every screen.
        guard let screen = NSScreen.screens.first(where: {
            $0.frame.intersects(rect) && rect.maxY >= $0.frame.maxY - NSStatusBar.system.thickness
        }) else { return false }
        let preferred = contentViewController.preferredContentSize
        let size = preferred.width > 0 && preferred.height > 0 ? preferred : contentViewController.view.fittingSize
        // visibleFrame keeps the panel below the menu bar even when the button is inset.
        var frame = Self.frame(size: size, anchor: rect, screen: screen.visibleFrame)
        frame.origin.y = min(frame.origin.y, screen.visibleFrame.maxY - size.height - 4)
        // Setting the same frame can trigger another SwiftUI preferred-size callback.
        if panel.frame != frame { panel.setFrame(frame, display: true, animate: false) }
        return true
    }

    func performClose(_ sender: Any?) {
        panel.orderOut(sender)
        updateAnchorHighlight()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        localMonitor = nil
        globalMonitor = nil
        spaceObserver = nil
    }

    private func isOverAnchor(_ event: NSEvent) -> Bool {
        guard let anchor, let window = anchor.window else { return false }
        // The pointer may have moved by the time a global monitor delivers the click.
        let location = event.window.map { $0.convertPoint(toScreen: event.locationInWindow) }
            ?? event.locationInWindow
        return window.convertToScreen(anchor.convert(anchor.bounds, to: nil)).contains(location)
    }

    private func installDismissalMonitors() {
        guard localMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    if let window = event.window, window !== self.panel,
                       Self.contains(window, in: self.panel) { return event }
                    self.performClose(nil)
                    return nil
                }
            } else if !Self.contains(event.window, in: self.panel) {
                let overAnchor = self.isOverAnchor(event)
                if overAnchor && event.type == .leftMouseDown {
                    // Consume the down event so the button cannot reopen on mouse-up.
                    self.performClose(nil)
                    return nil
                }
                if !overAnchor { self.performClose(nil) }
            }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, !self.isOverAnchor(event) else { return }
            self.performClose(nil)
        }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.performClose(nil) }
        }
    }

    static func contains(_ window: NSWindow?, in root: NSWindow) -> Bool {
        var candidate = window
        while let current = candidate {
            if current === root { return true }
            candidate = current.parent
        }
        return false
    }

    func windowDidResignKey(_ notification: Notification) {
        // A SwiftUI popover becomes key after the parent resigns it.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isShown else { return }
            if !Self.contains(NSApp.keyWindow, in: self.panel) { self.performClose(nil) }
        }
    }
}

private final class PopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class PopupContentController: NSViewController {
    let content: NSViewController
    var sizeChanged: (() -> Void)?

    init(content: NSViewController) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
        addChild(content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        view = background
        content.view.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(content.view)
        NSLayoutConstraint.activate([
            content.view.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            content.view.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            content.view.topAnchor.constraint(equalTo: background.topAnchor),
            content.view.bottomAnchor.constraint(equalTo: background.bottomAnchor)
        ])
    }

    override func preferredContentSizeDidChange(for container: NSViewController) {
        super.preferredContentSizeDidChange(for: container)
        sizeChanged?()
    }
}
