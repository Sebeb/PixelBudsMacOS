import SwiftUI
import KeyboardShortcuts
import HeadphoneCore

// MARK: - Tab enum

enum SettingsTab: String, CaseIterable {
    case general  = "General"
    case controls = "Controls"
    case audio    = "Audio"
    case extensions = "Extensions"
    case about    = "About"

    var title: String { NSLocalizedString(rawValue, comment: "Settings pane title") }

    var icon: String {
        switch self {
        case .general:  return "gearshape"
        case .controls: return "hand.tap"
        case .audio:    return "waveform"
        case .extensions: return "puzzlepiece.extension"
        case .about:    return "info.circle"
        }
    }
}

// MARK: - Root

struct SettingsView: View {
    @ObservedObject var model: BudsViewModel
    @ObservedObject var loginItem: LoginItemManager
    var extensionHost: ExtensionHost? = nil
    var bluetoothAccess: BluetoothAccess? = nil

    @AppStorage(StatusDisplay.batteryKey) private var batteryMode = StatusDisplay.defaultBatteryMode.rawValue
    @AppStorage(StatusDisplay.noiseKey) private var noiseSymbols = true
    @AppStorage(StatusDisplay.autohideKey) private var autohideMode = StatusAutohideMode.off.rawValue
    @AppStorage(StatusDisplay.hideDisconnectedKey) private var hideDisconnected = false
    let tab: SettingsTab
    var spectrumMonitor: OutputSpectrumMonitor? = nil

    var body: some View {
        detailContent
            .frame(width: 600, height: 520)
            .onAppear { loginItem.refresh() }
            .onDisappear { if tab == .audio { spectrumMonitor?.stop() } }
            .onChange(of: model.snapshot?.neutral?.context) { _, _ in spectrumMonitor?.stop() }

    }

    // MARK: Detail scaffold

    @ViewBuilder
    private var detailContent: some View {
        VStack(spacing: 0) {
            if let bluetoothAccess { BluetoothAccessView(access: bluetoothAccess) }
            // Persistent non-scrolling area: connection state (when notable) + banners
            if tab != .extensions { statusAndBanners }
            // Per-tab scrollable content
            switch tab {
            case .general:  generalTab
            case .controls: controlsTab
            case .audio:    audioTab
            case .about:    aboutTab
            case .extensions:
                if let extensionHost { ExtensionSettingsPage(host: extensionHost) }
            }
        }
    }

    @ViewBuilder
    private var statusAndBanners: some View {
        let showConnection = model.connectionState != .connected
        let showError = model.lastWriteError != nil
        if showConnection || showError {
            VStack(spacing: 10) {
                if showConnection { connectionSection }
                if showError { writeErrorBanner }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
        }
    }

    // MARK: - General tab

    private var generalTab: some View {
        SettingsPage {
            SettingsSection("Menu Bar") {
                SettingsPicker("Battery", selection: $batteryMode) {
                    ForEach(StatusBatteryMode.allCases, id: \.rawValue) { mode in
                        Text(mode.label).tag(mode.rawValue)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) {
                        Text("Autohide")
                        Spacer(minLength: 8)
                        AutohideMenu(selection: $autohideMode, batteryHidden: batteryMode == StatusBatteryMode.hidden.rawValue)
                            .fixedSize()
                            .accessibilityLabel("Autohide")
                    }
                    Text((StatusAutohideMode(rawValue: autohideMode) ?? .off).explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.body)
                Toggle("Show noise-control icon", isOn: $noiseSymbols)
                Toggle("Hide menu bar icon when disconnected", isOn: $hideDisconnected)
                if hideDisconnected || (!noiseSymbols && autohideMode == StatusAutohideMode.batteryAndDeviceIcons.rawValue) {
                    Label("Open Pixel Buds Bar to access preferences when its icon is hidden.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if model.lastKnown != nil, model.snapshot?.neutral?.artworkVariantID == nil, !model.appearanceChoices.isEmpty {
                SettingsSection("Appearance") {
                    SettingsPicker("Device color", selection: Binding<String?>(
                        get: { model.effectiveArtworkSelection },
                        set: { model.selectArtwork($0) }
                    )) {
                        Text("Automatic").tag(String?.none)
                        ForEach(model.appearanceChoices) { artwork in
                            Text(artwork.label).tag(Optional(artwork.id))
                        }
                    }
                }
            }
            SettingsSection("Application") {
                RaycastInstallView(supportsAdaptive: RaycastExtensionSync.supportsAdaptive(
                    selectedID: model.selectedDeviceID, devices: model.pairedDevices))
                Toggle(isOn: Binding(
                    get: { loginItem.state == .enabled || loginItem.state == .requiresApproval },
                    set: { loginItem.setEnabled($0) }
                )) {
                    labeledRow(String(localized: "Launch at login"), loginItemSubtitle)
                }
                HStack(alignment: .top) {
                    labeledRow(
                        String(localized: "Find device shortcut"),
                        String(localized: "Global hotkey for the selected device's Find action. Click the field and press your combination, or clear it to disable.")
                    )
                    Spacer()
                    KeyboardShortcuts.Recorder(for: .ringBuds)
                }
                HStack {
                    Text("Noise control shortcut")
                    Spacer()
                    KeyboardShortcuts.Recorder(for: .cycleNoiseMode)
                }
                HStack {
                    Text("Noise control off shortcut")
                    Spacer()
                    KeyboardShortcuts.Recorder(for: .noiseControlOff)
                }
                HStack {
                    Text("Ambient mode shortcut")
                    Spacer()
                    KeyboardShortcuts.Recorder(for: .ambientMode)
                }
                HStack {
                    Text("ANC on shortcut")
                    Spacer()
                    KeyboardShortcuts.Recorder(for: .noiseCancellationOn)
                }
                if loginItem.state == .requiresApproval {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Approval required in System Settings.", comment: "Login item approval prompt")
                            .font(.caption)
                        Spacer()
                        Button(String(localized: "Open Login Items", comment: "Button to open Login Items settings")) {
                            loginItem.openLoginItemsSettings()
                        }
                        .controlSize(.small)
                    }
                }
                if let err = loginItem.lastError {
                    Text(err).font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    private var controlsTab: some View {
        SettingsPage {
            featureSections(audio: false)
            SettingsSection("Assistant action") {
                Text("Unavailable").foregroundStyle(.secondary)
                    .accessibilityLabel("Assistant action unavailable")
            }
        }
    }
    private var audioTab: some View {
        SettingsPage { featureSections(audio: true) }
    }
    @ViewBuilder private func featureSections(audio: Bool) -> some View {
        if let snapshot = model.snapshot?.neutral {
            ForEach(FeaturePresentation.groups(snapshot.profile.features, audio: audio)) { group in
                SettingsSection(LocalizedStringKey(group.title)) {
                    if audio, group.features.contains(where: { $0.editor == .equalizer }), let spectrumMonitor {
                        OutputSpectrumFeatureGroup(monitor: spectrumMonitor,
                            separateGraph: !group.features.contains(where: Self.hasFrequencyAxis)) { spectrum in
                                featureEditors(group, snapshot: snapshot, spectrum: spectrum)
                            }
                    } else {
                        featureEditors(group, snapshot: snapshot)
                    }
                }
            }
        } else {
            SettingsSection { Text("Device controls unavailable").foregroundStyle(.secondary) }
        }
    }
    private static func hasFrequencyAxis(_ feature: FeatureDescriptor) -> Bool {
        let frequencies = feature.eqBands.compactMap(\.frequencyHz)
        return frequencies.count > 1 && frequencies.count == feature.eqBands.count
            && frequencies.allSatisfy { $0.isFinite && $0 > 0 }
            && zip(frequencies, frequencies.dropFirst()).allSatisfy { $0 < $1 }
    }

    private func featureEditors(_ group: FeaturePresentationGroup, snapshot: DeviceSnapshot,
                                spectrum: [Double] = []) -> some View {
        ForEach(group.features, id: \.id) { descriptor in
            NativeFeatureEditor(descriptor: descriptor,
                state: snapshot.features.first { $0.id == descriptor.id },
                connected: model.connectionState == .connected,
                dependencyBlock: NativeFeatureDependencies.blockingReason(for: descriptor, snapshot: snapshot),
                spectrum: spectrum) {
                    model.setFeature(descriptor, value: $0, context: snapshot.context)
                }
                .id("\(snapshot.context.sessionID)-\(descriptor.id)")
        }
    }

    private var aboutTab: some View {
        SettingsPage {
            SettingsSection("Connection") { connectionSection }
            if let snapshot = model.snapshot?.neutral {
                ForEach(snapshot.profile.components, id: \.id) { descriptor in
                    if let component = snapshot.components.first(where: { $0.id == descriptor.id }) {
                        SettingsSection(LocalizedStringKey(descriptor.name)) {
                            infoRow("Firmware", component.firmware ?? "Unknown")
                            infoRow("Serial", component.serial ?? "Unknown", monospaced: true)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Shared section views

    @ViewBuilder
    private var connectionSection: some View {
        SettingsSection {
            switch model.connectionState {
            case .idle:
                Label("Not connected", systemImage: "circle.dotted")
                    .foregroundStyle(.secondary)
            case .connecting:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Connecting…", comment: "Connection state").foregroundStyle(.secondary)
                }
            case .connected:
                HStack(spacing: 6) {
                    Circle().fill(.green).frame(width: 6, height: 6)
                    Text(model.snapshot?.deviceName ?? model.lastKnown?.deviceName ?? String(localized: "Headphones"))
                }
            case .error(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var writeErrorBanner: some View {
        if let message = model.lastWriteError {
            SettingsSection {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button {
                        model.clearWriteError()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("Dismiss")
                }
            }
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private func labeledRow(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var loginItemSubtitle: String {
        switch loginItem.state {
        case .enabled:          return String(localized: "Will start automatically when you log in.", comment: "Login item subtitle")
        case .requiresApproval: return String(localized: "Registered, but macOS needs you to approve it.", comment: "Login item subtitle")
        case .notRegistered:    return String(localized: "Off - start the app manually.", comment: "Login item subtitle")
        case .notFound:         return String(localized: "App bundle not found by macOS - try moving it to /Applications.", comment: "Login item subtitle")
        }
    }

    private func infoRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value.isEmpty ? "-" : value)
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private func placeholder(_ text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func toggleRow(
        title: String,
        subtitle: String,
        value: Bool?,
        onChange: @escaping (Bool) -> Void
    ) -> some View {
        let binding = Binding<Bool>(
            get: { value ?? false },
            set: onChange
        )
        return Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(value == nil || model.connectionState != .connected)
    }

}

struct AutohideMenu: NSViewRepresentable {
    @Binding var selection: String
    let batteryHidden: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.isBordered = false
        button.font = .systemFont(ofSize: NSFont.systemFontSize)
        button.setAccessibilityLabel("Autohide")
        button.menu?.autoenablesItems = false
        for mode in StatusAutohideMode.allCases {
            button.addItem(withTitle: mode.label)
            button.lastItem?.representedObject = mode.rawValue
        }
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectMode(_:))
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        for item in button.itemArray {
            item.isEnabled = !(batteryHidden && item.representedObject as? String == StatusAutohideMode.batteryIndicators.rawValue)
        }
        button.selectItem(withTitle: (StatusAutohideMode(rawValue: selection) ?? .off).label)
    }

    final class Coordinator: NSObject {
        var parent: AutohideMenu
        init(_ parent: AutohideMenu) { self.parent = parent }

        @objc func selectMode(_ button: NSPopUpButton) {
            guard let item = button.selectedItem, item.isEnabled else {
                button.selectItem(withTitle: (StatusAutohideMode(rawValue: parent.selection) ?? .off).label)
                return
            }
            parent.selection = item.representedObject as! String
        }
    }
}
