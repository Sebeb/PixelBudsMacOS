import AppKit
import HeadphoneCore

struct PopupComponent: Identifiable {
    struct Kind: RawRepresentable, Hashable, CaseIterable {
        var rawValue: String
        static let left = Self(rawValue: "Left")
        static let right = Self(rawValue: "Right")
        static let caseUnit = Self(rawValue: "Case")
        static let headset = Self(rawValue: "Headset")
        static let allCases = [left, caseUnit, right]
        var pictureKind: Kind { self == .left ? .right : self == .right ? .left : self }
    }
    let kind: Kind
    let percent: Int32?
    let status: BudsDisplayState.ComponentStatus
    let assetName: String
    var componentID: String? = nil
    var id: String { componentID ?? kind.rawValue }
    var available: Bool { status != .disconnected && status != .updating }
    var batteryLabel: String { percent.map { "\($0)%" } ?? "\u{2014}" }

    var image: NSImage {
        if assetName.hasPrefix("/"), let image = NSImage(contentsOfFile: assetName) { return image }
        if let url = DeviceArtwork.resourceURL(assetName, extension: "png"),
           let image = NSImage(contentsOf: url) { return image }
        if !Kind.allCases.contains(kind) {
            let image = NSImage(systemSymbolName: "headphones", accessibilityDescription: kind.rawValue)!
            image.isTemplate = true
            return image
        }
        let url = DeviceArtwork.resourceURL("Placeholder-\(kind.pictureKind.rawValue)", extension: "svg")
            ?? DeviceArtwork.resourceURL("Placeholder-Case", extension: "svg")!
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
    var pendingAnc: NoiseMode? = nil
    var resourcesURL: URL? = nil
    var catalogProfile: ModelProfile? = nil

    var connected: Bool { connection == .connected && snapshot != nil }
    private var live: BudsViewModel.BudsSnapshot? { connected ? snapshot : nil }
    var deviceName: String { live?.deviceName ?? retained?.deviceName ?? "Headphones" }
    var deviceModel: PresentationModel {
        if let model = live?.model, model != .unknown { return model }
        return retained?.model ?? .unknown
    }
    var artwork: DeviceArtwork? {
        guard let profile = artworkProfile else { return nil }
        return DeviceArtwork.resolved(profile: profile,
            reported: live?.neutral?.artworkVariantID ?? retained?.neutral?.artworkVariantID ?? retained?.reportedModelID.map(String.init),
            selected: retained?.selectedVariantID ?? retained?.selectedArtworkID.map(String.init),
            resourcesURL: live?.resourcesURL ?? resourcesURL)
    }
    var codec: String? { live?.activeCodec }
    var findTargets: [ChoiceDescriptor] {
        guard let profile = live?.neutral?.profile else { return [] }
        let ids = profile.features.first { $0.id == CommonFeature.find }?.componentIDs ?? []
        return profile.components.filter { ids.contains($0.id) }.map { .init(id: $0.id, name: $0.name) }
    }
    var canRing: Bool { live?.canRingBuds == true }
    var isRinging: Bool {
        guard canRing else { return false }
        if let neutral = live?.neutral {
            guard case .choices(let ids) = neutral.features.first(where: { $0.id == CommonFeature.find })?.value else { return false }
            return !ids.isEmpty
        }
        return (live?.ringingComponents ?? 0) != 0
    }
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
    var selectedAnc: NoiseMode? {
        if connected, let pendingAnc { return pendingAnc }
        if let mode = live?.anc, mode != .unknown { return mode }
        return retained?.anc
    }
    var ancEnabled: Bool {
        guard connected else { return false }
        if let neutral = live?.neutral {
            return neutral.features.first { $0.id == CommonFeature.noiseControl }?.availability == .ready
        }
        return true
    }
    var modes: [NoiseMode] {
        if let profile = live?.neutral?.profile ?? retained?.neutral?.profile {
            return (profile.features.first { $0.id == CommonFeature.noiseControl }?.noiseModes ?? []).map {
                NoiseMode(id: $0.id, name: $0.name, category: $0.category)
            }
        }
        return [.off, .active, .aware] + (deviceModel.supportsAdaptiveAnc ? [.adaptive] : [])
    }
    var components: [PopupComponent] {
        if let value = live?.neutral ?? retained?.neutral {
            return (artworkProfile ?? value.profile).components.map { descriptor in
                let state = value.components.first { $0.id == descriptor.id }
                let kind: PopupComponent.Kind = descriptor.role == .left ? .left : descriptor.role == .right ? .right : descriptor.role == .caseUnit ? .caseUnit : .init(rawValue: descriptor.name)
                let variantReference = artwork?.variant.components.first { $0.id == descriptor.id }?.popupArtwork
                let reference = variantReference ?? descriptor.popupArtwork
                let path = reference.flatMap { (live?.resourcesURL ?? resourcesURL)?.appendingPathComponent($0.path).path }
                return PopupComponent(kind: kind, percent: state?.batteryPercent.map(Int32.init),
                    status: updating ? .updating : BudsDisplayState.status(connected: connected,
                        batteryKnown: state?.batteryPercent != nil, charging: state?.charging == true,
                        inCase: state?.placement == .docked, inEar: state?.wearing == true),
                    assetName: path ?? "Unknown-\(kind.rawValue)", componentID: descriptor.id)
            }
        }
        return PopupComponent.Kind.allCases.map { kind in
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
            default:
                known = live?.caseChargingKnown == true
                current = live?.caseBattery; cached = retained?.caseBattery
                charging = live?.caseCharging == true; inCase = false; inEar = false
            }
            return PopupComponent(kind: kind, percent: known ? current : cached,
                                  status: nativeConnected && !connected ? .updating : BudsDisplayState.status(connected: connected, batteryKnown: known,
                                      charging: charging, inCase: inCase, inEar: inEar),
                                  assetName: "Unknown-\(kind.rawValue)")
        }
    }
}
