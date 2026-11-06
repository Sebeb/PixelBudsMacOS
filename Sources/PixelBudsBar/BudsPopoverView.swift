import SwiftUI
import HeadphoneCore

struct BudsPopoverView: View {
    @ObservedObject var model: BudsViewModel
    var bluetoothAccess: BluetoothAccess? = nil
    var checkForUpdates: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            if let bluetoothAccess { BluetoothAccessView(access: bluetoothAccess) }
            PopupContentView(
                presentation: PopupPresentation(snapshot: model.snapshot, retained: model.lastKnown,
                                                connection: model.connectionState,
                                                nativeConnected: model.nativeConnected,
                                                pendingAnc: model.pendingAnc, resourcesURL: model.selectedResourcesURL,
                                                catalogProfile: model.selectedCatalogProfile),
                writeError: model.lastWriteError,
                setAnc: model.setAnc,
                clearError: model.clearWriteError,
                ring: model.ringBuds,
                find: model.findComponents,
                devices: model.pairedDevices,
                deviceArtworks: model.deviceArtworks,
                selectedDeviceID: model.selectedDeviceID,
                selectDevice: model.selectDevice,
                refreshDevices: model.refreshPairedDevices,
                connect: model.connectSelectedDevice,
                reconnect: model.forceReconnect,
                checkForUpdates: checkForUpdates
            )
        }
        .onAppear {
            bluetoothAccess?.refresh()
            model.refreshPairedDevices()
            model.acquireConnection()
            model.refreshWhenPopoverOpens()
        }
        .onDisappear { model.releaseConnection() }
    }
}

struct PopupContentView: View {
    @Namespace private var noiseSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dismissMenuBarPopup) private var dismissMenuBarPopup

    let presentation: PopupPresentation
    var writeError: String? = nil
    var setAnc: (NoiseMode) -> Void = { _ in }
    var clearError: () -> Void = {}
    var ring: (FindTarget) -> Void = { _ in }
    var find: ([String], Bool) -> Void = { _, _ in }

    var devices: [PairedBuds] = []
    var deviceArtworks: [String: DeviceArtwork] = [:]
    var selectedDeviceID: String? = nil
    var selectDevice: (String) -> Void = { _ in }
    var refreshDevices: () -> Void = {}
    var connect: () -> Void = {}
    var reconnect: () -> Void = {}
    var checkForUpdates: () -> Void = {}
    @State private var showingDevices = false
    @State private var connectSlotHeight: CGFloat = 0

    private var showsConnect: Bool {
        selectedDeviceID != nil && !presentation.nativeConnected && !presentation.connected && presentation.connection != .connecting
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Button {
                        refreshDevices()
                        showingDevices.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Text(presentation.deviceName).font(.headline).lineLimit(2)
                            if devices.count > 1 {
                                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(devices.count < 2)
                    .accessibilityLabel("Select headphones: \(presentation.deviceName)")
                    .popover(isPresented: $showingDevices, arrowEdge: .bottom) {
                        VStack(spacing: 2) {
                            ForEach(devices) { device in
                                Button {
                                    selectDevice(device.id)
                                    showingDevices = false
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(nsImage: deviceImage(device))
                                            .interpolation(.high)
                                            .resizable().scaledToFit().frame(width: 38, height: 46)
                                            .accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(device.name).font(.body.weight(.medium))
                                            Text(device.model.displayName).font(.caption).foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        ConnectionPill(label: device.id == selectedDeviceID ? presentation.statusLabel :
                                            (device.connected ? "Connected" : "Disconnected"),
                                            connected: device.id == selectedDeviceID ? presentation.connected : device.connected,
                                            updating: device.id == selectedDeviceID && presentation.updating)
                                        Image(systemName: "checkmark").font(.caption.weight(.semibold))
                                            .opacity(device.id == selectedDeviceID ? 1 : 0)
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(device.id == selectedDeviceID ? [.isSelected] : [])
                            }
                        }
                        .padding(6).frame(width: 390)
                    }
                    ConnectionPill(label: presentation.statusLabel, connected: presentation.connected,
                                   updating: presentation.updating)
                }
                ConnectControl(action: connect)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { connectSlotHeight = $0 }
                .modifier(ConnectSlot(height: showsConnect ? connectSlotHeight : 0))
                .clipped()
                .opacity(showsConnect ? 1 : 0)
                .disabled(!showsConnect)
                .allowsHitTesting(showsConnect)
                .accessibilityHidden(!showsConnect)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: showsConnect)
            }
            batteryContent
            if !presentation.modes.isEmpty {
                HStack(spacing: 2) {
                    ForEach(presentation.modes) { mode in
                        noiseButton(mode)
                    }
                }
                .padding(3)
                .background(.primary.opacity(0.06), in: Capsule())
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: presentation.selectedAnc)
            }

            if let writeError {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(writeError).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(action: clearError) { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(8)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            }
            HStack(spacing: 12) {
                Menu {
                    Button("Reconnect", action: reconnect)
                    Button("Check for Updates…", action: checkForUpdates)
                    Divider()
                    Button("Quit Pixel Buds Bar") { NSApp.terminate(nil) }
                        .keyboardShortcut("q")
                } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("More")
                .help("More")
                Spacer()
                if presentation.canRing {
                    RingControl(isRinging: presentation.isRinging, targets: presentation.findTargets, find: find)
                }
                Button {
                    NotificationCenter.default.post(name: .openPixelBudsSettings, object: nil)
                } label: { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help("Settings…")
            }
            .controlSize(.small)
        }
        .padding(PopupArtworkLayout.padding)
        .frame(width: PopupArtworkLayout.popupWidth)
        .onExitCommand {
            if showingDevices { showingDevices = false }
            else if let dismissMenuBarPopup { dismissMenuBarPopup() }
            else { dismiss() }
        }
    }

    @ViewBuilder
    private var batteryContent: some View {
        let components = presentation.components
        if let product = presentation.productImage {
            let width = PopupArtworkLayout.imageWidth(product.size, height: PopupArtworkLayout.productHeight,
                                                      availableWidth: PopupArtworkLayout.contentWidth)
            VStack(spacing: 10) {
                Image(nsImage: product).resizable().scaledToFit()
                    .frame(width: width, height: PopupArtworkLayout.productHeight)
                    .opacity(presentation.connected ? 1 : 0.4)
                    .accessibilityHidden(true)
                HStack(alignment: .top, spacing: PopupArtworkLayout.spacing) {
                    ForEach(components) { component in
                        PopupBatteryCard(component: component,
                            image: presentation.componentStatusImage(id: component.id) ?? component.image,
                            width: PopupArtworkLayout.componentWidth(count: components.count, availableWidth: width),
                            imageHeight: 18)
                    }
                }
            }
        } else {
            HStack(alignment: .top, spacing: PopupArtworkLayout.spacing) {
                ForEach(components) { component in
                    let image = component.image
                    PopupBatteryCard(component: component, image: image,
                        width: PopupArtworkLayout.imageWidth(image.size, height: PopupArtworkLayout.componentHeight,
                            availableWidth: PopupArtworkLayout.componentWidth(count: components.count,
                                availableWidth: PopupArtworkLayout.contentWidth)),
                        imageHeight: PopupArtworkLayout.componentHeight)
                }
            }
        }
    }

    private func deviceImage(_ device: PairedBuds) -> NSImage {
        PopupComponent(kind: .left, percent: nil, status: .disconnected,
                       assetName: deviceArtworks[device.id]?.left ?? "Unknown-Left").image
    }

    private func noiseButton(_ mode: NoiseMode) -> some View {
        let selected = presentation.selectedAnc == mode
        let enabled = presentation.ancEnabled
        let title = mode.name
        return Button { setAnc(mode) } label: {
            VStack(spacing: 4) {
                Image(nsImage: NoiseControlIcon.image(for: mode) ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: mode.name)!)
                    .resizable().frame(width: 22, height: 22)
                    .accessibilityHidden(true)
                Text(title).font(.caption2).lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.8))
            .background {
                if selected {
                    Capsule().fill(enabled ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.13))
                        .matchedGeometryEffect(id: "noiseSelection", in: noiseSelection)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

struct ConnectionPill: View {
    let label: String
    let connected: Bool
    var updating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let height: CGFloat = 26
    private let inset: CGFloat = 6

    var body: some View {
        HStack(spacing: 7) {
            Text(label)
                .lineLimit(1)
                .fixedSize()
            Group {
                if updating {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
                        let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360
                        Circle()
                            .strokeBorder(AngularGradient(colors: [.green.opacity(0), .green], center: .center),
                                          lineWidth: 2)
                            .rotationEffect(.degrees(reduceMotion ? 0 : phase))
                    }
                } else {
                    Circle().fill(connected ? Color.green : Color.secondary)
                }
            }
            // Concentric circles keep the same inset around the capsule's end.
            .frame(width: height - 2 * inset, height: height - 2 * inset)
            .accessibilityHidden(true)
        }
        .font(.caption)
        .padding(.horizontal, inset)
        .frame(height: height)
        .background(.primary.opacity(0.05), in: Capsule())
    }
}

private struct PopupBatteryCard: View {
    let component: PopupComponent
    let image: NSImage
    let width: CGFloat
    let imageHeight: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: image)
                .interpolation(.high)
                .resizable().scaledToFit()
                .frame(width: width, height: imageHeight)
                .opacity(component.available ? 1 : 0.4)
                .accessibilityHidden(true)
            GeometryReader { geometry in
                let fillWidth = geometry.size.width * (component.percent.map { StatusDisplay.batteryFillFraction(level: $0) } ?? 0)
                let labelWidth = ceil((component.batteryLabel as NSString).size(withAttributes: [.font: batteryFont]).width)
                    + (isCharging ? 11 : 0)
                let fitsInside = fillWidth >= labelWidth + 14
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(barColor)
                        .overlay { chargingHighlight(width: fillWidth) }
                        .clipShape(Capsule())
                        .frame(width: fillWidth)
                    let label = HStack(spacing: 3) {
                        Text(component.batteryLabel)
                        if isCharging {
                            Image(systemName: "bolt.fill")
                                .frame(width: 8)
                        }
                    }
                    .font(Font(batteryFont))
                    .fixedSize()
                    .position(x: min(max(labelWidth / 2,
                                         fitsInside ? fillWidth - 7 - labelWidth / 2 : fillWidth + 5 + labelWidth / 2),
                                     max(labelWidth / 2, geometry.size.width - labelWidth / 2)),
                              y: geometry.size.height / 2)
                    label.foregroundStyle(component.percent == nil ? Color.primary : barColor)
                    label.foregroundStyle(labelColor)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: fillWidth)
                        }
                }
            }
            .frame(height: 18)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(component.kind.rawValue) battery \(component.batteryLabel)")
            .accessibilityValue(isCharging ? "Charging" : "")
        }
        .frame(width: width)
    }

    private var batteryFont: NSFont { .monospacedDigitSystemFont(ofSize: 11, weight: .semibold) }

    private var isCharging: Bool {
        component.status == .charging || component.status == .chargingInCase
    }

    @ViewBuilder
    private func chargingHighlight(width: CGFloat) -> some View {
        if isCharging, let percent = component.percent, percent < 100, !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let highlightWidth = max(18, width * 0.5)
                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8
                LinearGradient(colors: [.clear, .white.opacity(0.7), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: highlightWidth)
                    .offset(x: -width / 2 - highlightWidth / 2 + (width + highlightWidth) * phase)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var barColor: Color {
        guard component.available, let percent = component.percent else { return Color(white: 0.7) }
        return percent < 20
            ? Color(red: 1, green: 0.55, blue: 0.55)
            : Color(red: 0.36, green: 0.82, blue: 0.48)
    }

    private var labelColor: Color {
        guard let percent = component.percent else { return .primary }
        guard component.available else { return Color(white: 0.1) }
        if percent < 20 {
            return Color(red: 0.25, green: 0.01, blue: 0.02)
        }
        return Color(red: 0.01, green: 0.16, blue: 0.05)
    }
}


struct RingControl: View {
    let isRinging: Bool
    let targets: [ChoiceDescriptor]
    var find: ([String], Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Group {
            if isRinging {
                Button { find(targets.map(\.id), false) } label: { Image(systemName: "bell.slash.fill") }
                    .buttonStyle(.borderless).accessibilityLabel("Stop ringing").help("Stop ringing")
            } else {
                Menu {
                    if targets.count > 1 { Button("Ring all") { find(targets.map(\.id), true) } }
                    ForEach(targets, id: \.id) { target in
                        Button("Ring " + target.name) { find([target.id], true) }
                    }
                    Divider()
                    Button("Stop ringing") { find(targets.map(\.id), false) }
                } label: { Image(systemName: "bell") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Find").help("Find")
            }
        }
    }
}

// Re-evaluate the layout at each animation step so NSHostingController publishes
// intermediate preferred sizes across the native panel boundary.
private struct ConnectSlot: AnimatableModifier {
    var height: CGFloat
    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(height: height, alignment: .top)
    }
}

struct ConnectControl: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Connect").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .clipShape(Capsule())
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 16)
    }
}
