import AppKit
import MaestroIOBluetooth

struct PopupComponent: Identifiable {
    enum Kind: String, CaseIterable {
        case left = "Left", caseUnit = "Case", right = "Right"

        var pictureKind: Kind {
            switch self {
            case .left: return .right
            case .caseUnit: return .caseUnit
            case .right: return .left
            }
        }
    }
    let kind: Kind
    let percent: Int32?
    let status: BudsDisplayState.ComponentStatus
    let assetName: String
    var id: String { kind.rawValue }
    var available: Bool { status != .disconnected && status != .updating }
    var batteryLabel: String { percent.map { "\($0)%" } ?? "\u{2014}" }

    var image: NSImage {
        if let url = DeviceArtwork.resourceURL(assetName, extension: "png"),
           let image = NSImage(contentsOf: url) { return image }
        let url = DeviceArtwork.resourceURL("Placeholder-\(kind.pictureKind.rawValue)", extension: "svg")!
        let image = NSImage(contentsOf: url)!
        image.isTemplate = true
        return image
    }
}

@MainActor
struct PopupPresentation {
    let snapshot: BudsViewModel.BudsSnapshot?
    let retained: BudsDisplayState?
    let connection: BudsViewModel.ConnectionState

    var nativeConnected: Bool = false
    var pendingAnc: MaestroPw_AncState? = nil

    var connected: Bool { connection == .connected && snapshot != nil }
    private var live: BudsViewModel.BudsSnapshot? { connected ? snapshot : nil }
    var deviceName: String { live?.deviceName ?? retained?.deviceName ?? "Pixel Buds" }
    var deviceModel: BudsConnection.Model {
        if let id = live?.reportedModelID ?? retained?.reportedModelID, let artwork = DeviceArtwork.find(id) { return artwork.model }
        if let model = live?.model, model != .unknown { return model }
        return retained?.model ?? .unknown
    }
    var artwork: DeviceArtwork? {
        DeviceArtwork.resolved(reported: live?.reportedModelID ?? retained?.reportedModelID,
                               selected: retained?.selectedArtworkID, model: deviceModel)
    }
    var codec: String? { live?.activeCodec }
    var canRing: Bool { live?.canRingBuds == true }
    var isRinging: Bool { canRing && (live?.ringingComponents ?? 0) != 0 }
    var updating: Bool { nativeConnected && !connected }
    var statusLabel: String {
        if updating { return "Updating" }
        switch connection {
        case .idle: return "Disconnected"
        case .connecting: return "Connecting…"
        case .connected: return connected ? "Connected" : "Disconnected"
        case .error: return "Error"
        }
    }
    var selectedAnc: MaestroPw_AncState? {
        if connected, let pendingAnc { return pendingAnc }
        if let mode = live?.anc, NoiseControlIcon.assetName(for: mode) != nil { return mode }
        return retained?.anc
    }
    var ancEnabled: Bool { connected }
    var modes: [MaestroPw_AncState] {
        [.off, .active, .aware] + ((live?.supportsAdaptiveAnc == true || deviceModel == .gen2) ? [.adaptive] : [])
    }
    var components: [PopupComponent] {
        PopupComponent.Kind.allCases.map { kind in
            let known: Bool
            let current: Int32?
            let cached: Int32?
            let charging: Bool
            let inCase: Bool
            let inEar: Bool
            switch kind {
            case .left:
                known = live?.leftBatteryKnown == true
                current = live?.leftBattery; cached = retained?.leftBattery
                charging = live?.leftCharging == true; inCase = live?.leftInCase == true
                inEar = live?.leftInEar == .inEar
            case .right:
                known = live?.rightBatteryKnown == true
                current = live?.rightBattery; cached = retained?.rightBattery
                charging = live?.rightCharging == true; inCase = live?.rightInCase == true
                inEar = live?.rightInEar == .inEar
            case .caseUnit:
                known = live?.caseChargingKnown == true
                current = live?.caseBattery; cached = retained?.caseBattery
                charging = live?.caseCharging == true; inCase = false; inEar = false
            }
            return PopupComponent(kind: kind, percent: known ? current : cached,
                                  status: nativeConnected && !connected ? .updating : BudsDisplayState.status(connected: connected, batteryKnown: known,
                                      charging: charging, inCase: inCase, inEar: inEar),
                                  assetName: artwork?.asset(for: kind.pictureKind) ?? "Unknown-\(kind.rawValue)")
        }
    }
}
