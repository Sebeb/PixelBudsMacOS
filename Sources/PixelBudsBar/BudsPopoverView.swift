import SwiftUI
import MaestroIOBluetooth

struct BudsPopoverView: View {
    @ObservedObject var model: BudsViewModel

    var body: some View {
        PopupContentView(
            presentation: PopupPresentation(snapshot: model.snapshot, retained: model.lastKnown,
                                            connection: model.connectionState),
            writeError: model.lastWriteError,
            setAnc: model.setAnc,
            clearError: model.clearWriteError,
            ring: model.ringBuds
        )
        .onAppear {
            model.acquireConnection()
            model.refreshWhenPopoverOpens()
        }
        .onDisappear { model.releaseConnection() }
    }
}

struct PopupContentView: View {
    @Namespace private var noiseSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let presentation: PopupPresentation
    var writeError: String? = nil
    var setAnc: (MaestroPw_AncState) -> Void = { _ in }
    var clearError: () -> Void = {}
    var ring: (GFPSChannel.RingTarget) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Text(presentation.deviceName)
                    .font(.headline)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 7) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(presentation.statusLabel)
                        if let codec = presentation.codec {
                            Text(codec).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Circle().fill(presentation.connected ? Color.green : Color.secondary)
                        .frame(width: 6, height: 6)
                }
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.primary.opacity(0.05), in: Capsule())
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
                Spacer()
                if presentation.canRing {
                    Menu {
                        Button("Ring both") { ring(.both) }
                        Button("Ring left only") { ring(.left) }
                        Button("Ring right only") { ring(.right) }
                        Divider()
                        Button("Stop ringing") { ring(.stop) }
                    } label: { Image(systemName: "bell") }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Find my buds")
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
            .foregroundStyle(enabled && selected ? Color.accentColor : Color.primary.opacity(0.8))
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

private struct PopupBatteryCard: View {
    let component: PopupComponent

    var body: some View {
        VStack(spacing: 6) {
            Text(component.kind.rawValue).font(.caption).foregroundStyle(.secondary)
            Image(nsImage: component.image)
                .resizable().scaledToFit()
                .frame(height: 108)
                .saturation(component.available ? 1 : 0)
                .opacity(component.available ? 1 : 0.4)
                .accessibilityHidden(true)
            Text(component.status.label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(barColor.opacity(0.65))
                        .frame(width: geometry.size.width * CGFloat(component.percent ?? 0) / 100)
                    Text(component.batteryLabel)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity)
                }
                .clipShape(Capsule())
            }
            .frame(height: 18)
            .accessibilityLabel("\(component.kind.rawValue) battery \(component.batteryLabel)")
        }
        .frame(maxWidth: .infinity)
    }

    private var barColor: Color {
        guard component.available, let percent = component.percent else { return .secondary }
        return percent < 20 ? .red : .green
    }
}
