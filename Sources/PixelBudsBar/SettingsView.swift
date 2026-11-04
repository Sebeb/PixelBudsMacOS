import SwiftUI
import KeyboardShortcuts
import MaestroIOBluetooth

// MARK: - Tab enum

enum SettingsTab: String, CaseIterable {
    case general  = "General"
    case controls = "Controls"
    case audio    = "Audio"
    case about    = "About"

    var title: String { NSLocalizedString(rawValue, comment: "Settings pane title") }

    var icon: String {
        switch self {
        case .general:  return "gearshape"
        case .controls: return "hand.tap"
        case .audio:    return "waveform"
        case .about:    return "info.circle"
        }
    }
}

// MARK: - Root

struct SettingsView: View {
    @ObservedObject var model: BudsViewModel
    @ObservedObject var loginItem: LoginItemManager

    @AppStorage(AppDelegate.autoOpenOnLaunchKey) private var autoOpenOnLaunch = true
    @AppStorage(StatusDisplay.batteryKey) private var batteryMode = StatusDisplay.defaultBatteryMode.rawValue
    @AppStorage(StatusDisplay.noiseKey) private var noiseSymbols = true
    @AppStorage(StatusDisplay.autohideKey) private var autohideMode = StatusAutohideMode.off.rawValue
    @AppStorage(StatusDisplay.hideDisconnectedKey) private var hideDisconnected = false
    let tab: SettingsTab

    var body: some View {
        detailContent
            .frame(width: 600, height: 520)
            .onAppear { loginItem.refresh() }
    }

    // MARK: Detail scaffold

    @ViewBuilder
    private var detailContent: some View {
        VStack(spacing: 0) {
            // Persistent non-scrolling area: connection state (when notable) + banners
            statusAndBanners
            // Per-tab scrollable content
            switch tab {
            case .general:  generalTab
            case .controls: controlsTab
            case .audio:    audioTab
            case .about:    aboutTab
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
                HStack(spacing: 12) {
                    Text("Autohide")
                    Spacer(minLength: 8)
                    AutohideMenu(selection: $autohideMode, batteryHidden: batteryMode == StatusBatteryMode.hidden.rawValue)
                        .fixedSize()
                        .accessibilityLabel("Autohide")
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
            if let retained = model.lastKnown, retained.reportedModelID == nil {
                SettingsSection("Appearance") {
                    SettingsPicker("Device color", selection: Binding<UInt32?>(
                        get: { model.effectiveArtworkSelection },
                        set: { model.selectArtwork($0) }
                    )) {
                        Text("Automatic").tag(UInt32?.none)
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
                Toggle(isOn: $autoOpenOnLaunch) {
                    labeledRow(
                        String(localized: "Open popover at launch"),
                        String(localized: "Pops the menu-bar popover every time the app starts so battery and connection are visible at a glance. Turn off for a quiet launch.")
                    )
                }
                HStack(alignment: .top) {
                    labeledRow(
                        String(localized: "Ring buds shortcut"),
                        String(localized: "Global hotkey that triggers \"Ring both\" from any app. Click the field and press your combination, or clear it to disable.")
                    )
                    Spacer()
                    KeyboardShortcuts.Recorder(for: .ringBuds)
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

    // MARK: - Controls tab

    private var controlsTab: some View {
        SettingsPage {
            SettingsSection("Controls") {
                toggleRow(
                    title: String(localized: "Conversation detection"),
                    subtitle: String(localized: "Switches to Transparency mode and pauses media when you start talking."),
                    value: model.snapshot?.conversationDetection,
                    onChange: model.setConversationDetection
                )
                toggleRow(
                    title: String(localized: "In-ear detection"),
                    subtitle: String(localized: "Pause media when an earbud is removed."),
                    value: model.snapshot?.onHeadDetection,
                    onChange: model.setOnHeadDetection
                )
                toggleRow(
                    title: String(localized: "Multipoint"),
                    subtitle: String(localized: "Stay connected to two Bluetooth devices at once."),
                    value: model.snapshot?.multipoint,
                    onChange: model.setMultipoint
                )
                toggleRow(
                    title: String(localized: "Mono audio"),
                    subtitle: String(localized: "Send the same mix to both earbuds so a single bud carries everything."),
                    value: model.snapshot?.monoAudio,
                    onChange: model.setMonoAudio
                )
            }
            SettingsSection("Gestures") {
                toggleRow(
                    title: String(localized: "Touch controls"),
                    subtitle: String(localized: "Tap, swipe and hold gestures on the earbuds."),
                    value: model.snapshot?.touchControls,
                    onChange: model.setTouchControls
                )
                if GesturePreferences.showsHoldActions(touchControls: model.snapshot?.touchControls) {
                    if let gc = model.snapshot?.gestureControl {
                        SettingsPicker("Left earbud hold", selection: gestureBinding(side: \.left, current: gc.left.type.value)) {
                            Text("Noise control", comment: "Hold gesture option").tag(MaestroPw_RegularActionTarget.actionTargetAncControl)
                            Text("Digital assistant", comment: "Hold gesture option").tag(MaestroPw_RegularActionTarget.actionTargetAssistantQuery)
                        }
                        SettingsPicker("Right earbud hold", selection: gestureBinding(side: \.right, current: gc.right.type.value)) {
                            Text("Noise control", comment: "Hold gesture option").tag(MaestroPw_RegularActionTarget.actionTargetAncControl)
                            Text("Digital assistant", comment: "Hold gesture option").tag(MaestroPw_RegularActionTarget.actionTargetAssistantQuery)
                        }
                    } else {
                        placeholder(String(localized: "Loading hold gesture…", comment: "Loading placeholder"))
                    }
                }
                if GesturePreferences.showsNoiseCycle(touchControls: model.snapshot?.touchControls,
                                                       gestures: model.snapshot?.gestureControl) {
                    Text("Noise Control Cycle").font(.subheadline.weight(.medium))
                    if let loop = model.snapshot?.ancGestureLoop {
                        for mode in GesturePreferences.supportedModes(adaptive: model.snapshot?.supportsAdaptiveAnc == true) {
                            noiseCycleToggle(mode, loop: loop)
                        }
                    } else {
                        placeholder(String(localized: "Loading ANC cycle…", comment: "Loading placeholder"))
                    }
                }
            }

        }
        .disabled(model.connectionState != .connected)
    }

    // MARK: - Audio tab

    private var audioTab: some View {
        SettingsPage {
            EqualizerSection(model: model)
            BalanceSection(model: model)
            HearingHealthSection(model: model)
        }
    }

    // MARK: - About tab

    /// Read-only device information. Shows connection state inline so the user
    /// always has somewhere to check "am I connected?" even when the status
    /// strip at the top of other tabs is hidden.
    private var aboutTab: some View {
        SettingsPage {
            SettingsSection("Connection") {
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
                        Text(model.snapshot?.deviceName ?? model.lastKnown?.deviceName ?? String(localized: "Pixel Buds"))
                    }
                case .error(let message):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                if let codec = model.snapshot?.activeCodec {
                    infoRow(String(localized: "Audio codec", comment: "Info row label"), codec)
                }
            }

            if let info = model.snapshot?.deviceInfo {
                SettingsSection("Firmware") {
                    infoRow(String(localized: "Left", comment: "Firmware side label"),  info.firmwareLeft)
                    infoRow(String(localized: "Right", comment: "Firmware side label"), info.firmwareRight)
                    if !info.firmwareCase.isEmpty {
                        infoRow(String(localized: "Case", comment: "Case firmware label"), info.firmwareCase)
                    }
                }
                SettingsSection("Serials") {
                    infoRow(String(localized: "Left", comment: "Serial side label"),  info.serialLeft,  monospaced: true)
                    infoRow(String(localized: "Right", comment: "Serial side label"), info.serialRight, monospaced: true)
                    if !info.serialCase.isEmpty {
                        infoRow(String(localized: "Case", comment: "Case serial label"), info.serialCase, monospaced: true)
                    }
                }
            } else {
                SettingsSection("Firmware") { placeholder(String(localized: "Loading device info…", comment: "Loading placeholder")) }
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
                    Text(model.snapshot?.deviceName ?? model.lastKnown?.deviceName ?? String(localized: "Pixel Buds"))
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

    private func gestureBinding(
        side: WritableKeyPath<MaestroPw_GestureControl, MaestroPw_DeviceGestureControl>,
        current: MaestroPw_RegularActionTarget
    ) -> Binding<MaestroPw_RegularActionTarget> {
        Binding(
            get: { current },
            set: { newValue in
                guard var gc = model.snapshot?.gestureControl else { return }
                gc[keyPath: side].type.value = newValue
                model.setGestureControl(gc)
            }
        )
    }

    private func noiseCycleToggle(_ mode: MaestroPw_AncState, loop: MaestroPw_AncrGestureLoop) -> some View {
        let adaptive = model.snapshot?.supportsAdaptiveAnc == true
        let title: LocalizedStringKey = switch mode {
        case .active: "Cancellation"
        case .off: "Off"
        case .aware: "Transparency"
        case .adaptive: "Adaptive"
        default: ""
        }
        return Toggle(isOn: Binding(
            get: { loop[keyPath: GesturePreferences.keyPath(for: mode)] },
            set: { enabled in
                guard let current = model.snapshot?.ancGestureLoop,
                      let updated = GesturePreferences.updating(current, mode: mode, enabled: enabled,
                                                               adaptive: adaptive) else { return }
                model.setAncGestureLoop(updated)
            }
        )) {
            HStack(spacing: 8) {
                Image(nsImage: NoiseControlIcon.image(for: mode)!)
                Text(title)
            }
        }
        .disabled(!GesturePreferences.canDeselect(mode, in: loop, adaptive: adaptive))
    }

}

// MARK: - Equalizer

/// 5-band parametric EQ with a live visual bar chart above the sliders.
/// `inProgress` captures the in-flight drag state so we fire exactly one RPC
/// write per gesture (on slider release) instead of one per tick.
private struct EqualizerSection: View {
    @ObservedObject var model: BudsViewModel
    @State private var inProgress: MaestroPw_EqBands?

    var body: some View {
        SettingsSection("Equalizer") {
            presetPicker
            volumeEqToggle
            if let bands = effectiveBands {
                // Mini bar chart - gives immediate visual feedback as you drag.
                EqVisual(bands: bands)
                slider(label: String(localized: "Low bass", comment: "EQ band label"),    keyPath: \.lowBass,    current: bands.lowBass)
                slider(label: String(localized: "Bass", comment: "EQ band label"),        keyPath: \.bass,       current: bands.bass)
                slider(label: String(localized: "Mid", comment: "EQ band label"),         keyPath: \.mid,        current: bands.mid)
                slider(label: String(localized: "Treble", comment: "EQ band label"),      keyPath: \.treble,     current: bands.treble)
                slider(label: String(localized: "Upper treble", comment: "EQ band label"),keyPath: \.upperTreble,current: bands.upperTreble)
                HStack {
                    Text("Each band ranges from -6 dB to +6 dB.", comment: "EQ caption")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(String(localized: "Reset to flat", comment: "EQ reset button")) {
                        var flat = MaestroPw_EqBands()
                        flat.lowBass = 0; flat.bass = 0; flat.mid = 0
                        flat.treble = 0; flat.upperTreble = 0
                        inProgress = nil
                        model.setEq(flat)
                    }
                    .controlSize(.small)
                }
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Loading equalizer…", comment: "Loading placeholder").foregroundStyle(.secondary)
                }
            }
        }
        .disabled(model.connectionState != .connected)
    }

    /// A menu-style picker that shows the active named preset (or "Custom" when
    /// the sliders are in a user-adjusted state). Selecting a preset writes all
    /// five bands at once and clears any in-flight drag state.
    @ViewBuilder
    private var presetPicker: some View {
        let selectedID = inProgress != nil ? "custom" : (model.snapshot?.eqPreset?.id ?? "custom")
        SettingsPicker("Preset", selection: Binding<String>(
            get: { selectedID },
            set: { id in
                inProgress = nil
                if let preset = EqPreset.all.first(where: { $0.id == id }) {
                    model.setEqPreset(preset)
                }
            }
        )) {
            ForEach(EqPreset.all) { preset in
                Text(preset.displayName).tag(preset.id)
            }
            Divider()
            Text("Custom").tag("custom")
        }
        .disabled(model.snapshot?.eq == nil || model.connectionState != .connected)
    }

    private var effectiveBands: MaestroPw_EqBands? {
        inProgress ?? model.snapshot?.eq
    }

    @ViewBuilder
    private var volumeEqToggle: some View {
        let value = model.snapshot?.volumeEqEnabled
        Toggle(isOn: Binding(
            get: { value ?? false },
            set: { model.setVolumeEqEnabled($0) }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Volume EQ", comment: "Volume EQ toggle title")
                Text("Boost bass automatically at low volume.", comment: "Volume EQ caption")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(value == nil || model.connectionState != .connected)
    }

    private func slider(
        label: String,
        keyPath: WritableKeyPath<MaestroPw_EqBands, Float>,
        current: Float
    ) -> some View {
        HStack {
            Text(label)
                .frame(width: 110, alignment: .leading)
            Slider(
                value: Binding(
                    get: { Double(effectiveBands?[keyPath: keyPath] ?? 0) },
                    set: { newValue in
                        var bands = effectiveBands ?? MaestroPw_EqBands()
                        bands[keyPath: keyPath] = Float(newValue)
                        inProgress = bands
                    }
                ),
                in: -6...6,
                onEditingChanged: { editing in
                    guard !editing, let bands = inProgress else { return }
                    model.setEq(bands)
                    inProgress = nil
                }
            )
            Text(String(format: "%+.1f dB", current))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
        }
    }
}

// MARK: - EQ Visual

/// Five-band bar chart rendered above the EQ sliders. Positive boosts grow
/// upward from the centre line; cuts grow downward. The bars animate smoothly
/// as `bands` changes (slider drag, preset switch, remote settings update).
private struct EqVisual: View {
    let bands: MaestroPw_EqBands

    private var values: [(label: String, value: Float)] {[
        ("Sub",  bands.lowBass),
        ("Bass", bands.bass),
        ("Mid",  bands.mid),
        ("Hi",   bands.treble),
        ("Air",  bands.upperTreble),
    ]}

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.label) { item in
                EqBarView(label: item.label, value: item.value)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(0.04))
        )
    }
}

/// Single vertical bar centred on a zero line. Uses a fixed-height three-zone
/// layout (positive zone / centre line / negative zone) so positive and
/// negative bars animate independently without repositioning each other.
private struct EqBarView: View {
    let label: String
    let value: Float  // -6 … +6 dB

    private let halfPx: CGFloat = 28   // height of each half-zone

    private var posH: CGFloat { value > 0 ? CGFloat( value) / 6.0 * halfPx : 0 }
    private var negH: CGFloat { value < 0 ? CGFloat(-value) / 6.0 * halfPx : 0 }

    var body: some View {
        VStack(spacing: 4) {
            VStack(spacing: 0) {
                // Positive zone - bar anchored at its bottom (the centre line)
                ZStack(alignment: .bottom) {
                    Color.clear.frame(height: halfPx)
                    if posH > 0 {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.accentColor)
                            .frame(width: 12, height: posH)
                    }
                }

                // Centre line
                Color.secondary.opacity(0.25)
                    .frame(height: 1)

                // Negative zone - bar anchored at its top (the centre line)
                ZStack(alignment: .top) {
                    Color.clear.frame(height: halfPx)
                    if negH > 0 {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.accentColor.opacity(0.5))
                            .frame(width: 12, height: negH)
                    }
                }
            }
            .animation(.spring(duration: 0.2), value: value)

            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Balance

/// Volume asymmetry between left and right earbud. Wire format: Int32 0…200,
/// even = left bias, odd = right bias, raw/2 = magnitude. Surfaced as
/// -100…+99 centred at 0.
private struct BalanceSection: View {
    @ObservedObject var model: BudsViewModel
    @State private var inProgress: Int?

    var body: some View {
        SettingsSection("Balance") {
            if let raw = model.snapshot?.volumeAsymmetry {
                let displayed = inProgress ?? Self.userValue(fromRaw: raw)
                HStack(spacing: 8) {
                    Text("L").foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { Double(displayed) },
                            set: { inProgress = Int($0.rounded()) }
                        ),
                        in: -100...99,
                        onEditingChanged: { editing in
                            guard !editing, let v = inProgress else { return }
                            model.setVolumeAsymmetry(Self.raw(fromUserValue: v))
                            inProgress = nil
                        }
                    )
                    Text("R").foregroundStyle(.secondary)
                }
                Text(Self.label(for: displayed))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                HStack {
                    Text("Bias playback towards one earbud. If L/R seems swapped on your firmware, let me know.", comment: "Balance caption")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(String(localized: "Center", comment: "Balance reset button")) {
                        inProgress = nil
                        model.setVolumeAsymmetry(0)
                    }
                    .controlSize(.small)
                }
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Loading balance…", comment: "Loading placeholder").foregroundStyle(.secondary)
                }
            }
        }
        .disabled(model.connectionState != .connected)
    }

    static func userValue(fromRaw raw: Int32) -> Int {
        let r = Int(raw)
        let magnitude = r / 2
        let isRightBias = r % 2 == 1
        return isRightBias ? magnitude : -magnitude
    }

    static func raw(fromUserValue v: Int) -> Int32 {
        let mag = abs(v)
        return Int32(mag * 2 + (v > 0 ? 1 : 0))
    }

    private static func label(for value: Int) -> String {
        if value == 0 { return String(localized: "Centered", comment: "Balance centered label") }
        if value < 0  { return String(localized: "Left +\(-value)%", comment: "Balance left bias label") }
        return String(localized: "Right +\(value)%", comment: "Balance right bias label")
    }
}

// MARK: - Hearing Health Section

private struct HearingHealthSection: View {
    @ObservedObject var model: BudsViewModel

    var body: some View {
        SettingsSection("Hearing Health") {
            volumeExposureToggle
        }
        .disabled(model.connectionState != .connected)
    }

    @ViewBuilder
    private var volumeExposureToggle: some View {
        if let enabled = model.snapshot?.volumeExposureNotifications {
            Toggle(isOn: Binding(
                get: { enabled },
                set: { model.setVolumeExposureNotifications($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Loud volume warnings", comment: "Hearing health toggle title")
                    Text("Notifies you after prolonged listening at high volume.",
                         comment: "Hearing health toggle subtitle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            HStack {
                Text("Loud volume warnings", comment: "Hearing health toggle title")
                Spacer()
                ProgressView().controlSize(.small)
            }
        }
    }
}

/// SwiftUI Picker does not forward disabled traits to individual macOS menu items.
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
