import SwiftUI
import MaestroIOBluetooth

struct BudsPopoverView: View {
    @ObservedObject var model: BudsViewModel
    var checkForUpdates: () -> Void = {}

    var body: some View {
        PopupContentView(
            presentation: PopupPresentation(snapshot: model.snapshot, retained: model.lastKnown,
                                            connection: model.connectionState,
                                            nativeConnected: model.nativeConnected,
                                            pendingAnc: model.pendingAnc),
            writeError: model.lastWriteError,
            setAnc: model.setAnc,
            clearError: model.clearWriteError,
            ring: model.ringBuds,
            devices: model.pairedDevices,
            deviceArtworks: model.deviceArtworks,
            selectedDeviceID: model.selectedDeviceID,
            selectDevice: model.selectDevice,
            refreshDevices: model.refreshPairedDevices,
            connect: model.connectSelectedDevice,
            reconnect: model.forceReconnect,
            checkForUpdates: checkForUpdates
        )
        .onAppear {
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

    let presentation: PopupPresentation
    var writeError: String? = nil
    var setAnc: (MaestroPw_AncState) -> Void = { _ in }
    var clearError: () -> Void = {}
    var ring: (GFPSChannel.RingTarget) -> Void = { _ in }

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
                    .accessibilityLabel("Select Pixel Buds: \(presentation.deviceName)")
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
                                            Text(deviceArtworks[device.id]?.name ?? device.model.displayName).font(.caption).foregroundStyle(.secondary)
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
            HStack(alignment: .top, spacing: 10) {
                ForEach(presentation.components) { component in
                    PopupBatteryCard(component: component)
                }
            }
            HStack(spacing: 2) {
                ForEach(presentation.modes, id: \.rawValue) { mode in
                    noiseButton(mode)
                }
            }
            .padding(3)
            .background(.primary.opacity(0.06), in: Capsule())
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: presentation.selectedAnc)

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
                    RingControl(isRinging: presentation.isRinging, ring: ring)
                }
                Button {
                    NotificationCenter.default.post(name: .openPixelBudsSettings, object: nil)
                } label: { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help("Settings…")
            }
            .controlSize(.small)
        }
        .padding(16)
        .frame(width: 360)
        .onExitCommand {
            if showingDevices { showingDevices = false }
            else { dismiss() }
        }
    }

    private func deviceImage(_ device: PairedBuds) -> NSImage {
        PopupComponent(kind: .left, percent: nil, status: .disconnected,
                       assetName: deviceArtworks[device.id]?.left ?? "Unknown-Left").image
    }

    private func noiseButton(_ mode: MaestroPw_AncState) -> some View {
        let selected = presentation.selectedAnc == mode
        let enabled = presentation.ancEnabled
        let title: String = switch mode {
        case .off: "Off"
        case .active: "ANC"
        case .aware: "Transparency"
        case .adaptive: "Adaptive"
        default: ""
        }
        return Button { setAnc(mode) } label: {
            VStack(spacing: 4) {
                Image(nsImage: NoiseControlIcon.image(for: mode)!)
                    .resizable().frame(width: 22, height: 22)
                    .accessibilityHidden(true)
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: component.image)
                .interpolation(.high)
                .resizable().scaledToFit()
                .frame(height: 108)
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
                    HStack(spacing: 3) {
                        Text(component.batteryLabel)
                        if isCharging {
                            Image(systemName: "bolt.fill")
                                .frame(width: 8)
                        }
                    }
                    .font(Font(batteryFont))
                    .foregroundStyle(component.percent == nil ? Color.primary : fitsInside ? labelColor : barColor)
                    .fixedSize()
                    .position(x: fitsInside ? fillWidth - 7 - labelWidth / 2 : fillWidth + 5 + labelWidth / 2,
                              y: geometry.size.height / 2)
                }
            }
            .frame(height: 18)
            .accessibilityLabel("\(component.kind.rawValue) battery \(component.batteryLabel)")
            .accessibilityValue(isCharging ? "Charging" : "")
        }
        .frame(maxWidth: .infinity)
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
    var ring: (GFPSChannel.RingTarget) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Group {
            if isRinging {
                Button { ring(.stop) } label: {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: hovering || reduceMotion)) { context in
                        Image(systemName: hovering ? "bell.slash.fill" : "bell.fill")
                            .foregroundStyle(hovering ? Color.red : Color.blue)
                            .shadow(color: hovering ? .clear : .blue.opacity(0.6), radius: 4)
                            .rotationEffect(.degrees(hovering || reduceMotion ? 0 : sin(context.date.timeIntervalSinceReferenceDate * 20) * 7))
                    }
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Stop ringing")
                .help("Stop ringing")
                .onHover { hovering = $0 }
                .onDisappear { hovering = false }
            } else {
                Menu {
                    Button("Ring both") { ring(.both) }
                    Button("Ring left") { ring(.left) }
                    Button("Ring right") { ring(.right) }
                } label: { Image(systemName: "bell") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Ring")
                .help("Find my buds")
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
