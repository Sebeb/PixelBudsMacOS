import Foundation
import HeadphoneCore
import ExtensionProtocol
import GalaxyBudsProtocol

/// Translation between neutral feature values and Galaxy Buds commands and reports.
enum Mapping {
    static func command(for operation: DeviceOperation, capabilities: Capabilities, status: Status?) -> Result<Command, MappingError> {
        guard capabilities.writable else { return .failure("This model is read-only in this extension") }
        switch operation {
        case .refresh:
            return .failure("Galaxy Buds push their status; there is no documented refresh request")
        case .find(let components, let active):
            guard capabilities.find else { return .failure("Find is not available") }
            guard Set(components) == ["left", "right"] else { return .failure("Both earbuds ring together") }
            return .success(active ? .findStart : .findStop)
        case .set(let id, let value):
            switch (id, value) {
            case (CommonFeature.noiseControl, .choice(let choice)):
                switch (capabilities.noiseControl, choice) {
                case (.modes, "off"): return .success(.noiseMode(.off))
                case (.modes, "noiseCancelling"): return .success(.noiseMode(.noiseReduction))
                case (.modes, "ambient"): return .success(.noiseMode(.ambient))
                case (.ambientToggle, "off"), (.ambientToggle, "ambient"): return .success(.ambient(choice == "ambient"))
                case (.ancToggle, "off"), (.ancToggle, "noiseCancelling"): return .success(.noiseReduction(choice == "noiseCancelling"))
                default: return .failure("Unsupported noise control mode \(choice)")
                }
            case (Catalog.ambientLevelFeature, .number(let level)):
                guard let maximum = capabilities.ambientLevelMaximum else { return .failure("Ambient level is not available") }
                guard level == level.rounded(), level >= 0, level <= Double(maximum) else {
                    return .failure("Ambient level must be 0 to \(maximum)")
                }
                return .success(.ambientLevel(Int(level)))
            case (CommonFeature.equalizer, .choice(let choice)):
                if choice == "off" { return .success(.equalizer(nil)) }
                guard let preset = EqualizerPreset.allCases.first(where: { Catalog.presetID($0) == choice }) else {
                    return .failure("Preset \(choice) cannot be selected from this extension")
                }
                return .success(.equalizer(preset))
            case (CommonFeature.touchControls, .boolean(let enabled)):
                if capabilities.advancedTouchLock {
                    // The advanced payload carries per-gesture bits; never write it without them.
                    guard case .advanced? = status?.touchLock else {
                        return .failure("Waiting for the device to report its touch settings")
                    }
                }
                return .success(.touchControls(enabled: enabled, current: status?.touchLock))
            default:
                return .failure("Unsupported feature or value for \(id)")
            }
        }
    }

    /// Returns true once a device report shows the requested value.
    static func expectation(for operation: DeviceOperation) -> (Status) -> Bool? {
        guard case .set(let id, let value) = operation else { return { _ in nil } }
        return { status in
            switch (id, value) {
            case (CommonFeature.noiseControl, .choice(let choice)): noiseChoice(status) == choice
            case (Catalog.ambientLevelFeature, .number(let level)): status.ambientLevel.map { Double($0) == level }
            case (CommonFeature.equalizer, .choice(let choice)): equalizerChoice(status) == choice
            case (CommonFeature.touchControls, .boolean(let enabled)): status.touchLock.map { $0.touchEnabled == enabled }
            default: nil
            }
        }
    }

    static func noiseChoice(_ status: Status) -> String? {
        if let mode = status.noiseMode {
            switch mode {
            case .off: return "off"
            case .noiseReduction: return "noiseCancelling"
            case .ambient: return "ambient"
            }
        }
        if let anc = status.ancEnabled { return anc ? "noiseCancelling" : "off" }
        if let ambient = status.ambientEnabled { return ambient ? "ambient" : "off" }
        return nil
    }

    static func equalizerChoice(_ status: Status) -> String? {
        guard let mode = status.equalizerMode else { return nil }
        if mode == 0 { return "off" }
        if let preset = EqualizerPreset(rawValue: UInt8(clamping: mode - 1)), mode <= 5 { return Catalog.presetID(preset) }
        // Upstream treats index 7 as the phone-defined custom table on Buds3 and newer.
        return mode == 7 ? "custom" : nil
    }

    static func component(_ id: String, _ bud: BudState?) -> ComponentState {
        guard let bud else { return ComponentState(id: id) }
        let placement: HeadphoneCore.Placement
        switch bud.placement {
        case .inCase?, .closedCase?: placement = .docked
        case .wearing?, .idle?: placement = .undocked
        default: placement = .unknown
        }
        let connected = bud.placement != .disconnected
        let wearing: Bool? = switch bud.placement {
        case .wearing?: true
        case .idle?, .inCase?, .closedCase?: false
        default: nil
        }
        return ComponentState(id: id, batteryPercent: connected ? bud.battery : nil, charging: bud.charging,
                              wearing: wearing, placement: placement)
    }

    static func snapshot(context: SessionContext, profile: ModelProfile, model: GalaxyModel?, status: Status?,
                         observedAt: Date?, revision: UInt64) -> DeviceSnapshot {
        var components: [ComponentState] = []
        for descriptor in profile.components {
            switch descriptor.role {
            case .left: components.append(component(descriptor.id, status?.left))
            case .right: components.append(component(descriptor.id, status?.right))
            case .caseUnit: components.append(ComponentState(id: descriptor.id, batteryPercent: status?.caseBattery))
            default: components.append(ComponentState(id: descriptor.id))
            }
        }
        let features = profile.features.map { descriptor -> FeatureState in
            guard let status else { return FeatureState(id: descriptor.id) }
            let value: FeatureValue?
            switch descriptor.id {
            case CommonFeature.noiseControl: value = noiseChoice(status).map(FeatureValue.choice)
            case Catalog.ambientLevelFeature: value = status.ambientLevel.map { .number(Double($0)) }
            case CommonFeature.equalizer: value = equalizerChoice(status).map(FeatureValue.choice)
            case CommonFeature.touchControls: value = status.touchLock.map { .boolean($0.touchEnabled) }
            // Delivery of a find request proves nothing about ringing, so no value is claimed.
            case CommonFeature.find: value = nil
            default: value = nil
            }
            return FeatureState(id: descriptor.id, value: value, availability: .ready, source: .device,
                                revision: revision, observedAt: observedAt)
        }
        return DeviceSnapshot(context: context, profile: profile, revision: revision, components: components, features: features)
    }
}

struct MappingError: Error, ExpressibleByStringLiteral, ExpressibleByStringInterpolation {
    let reason: String
    init(stringLiteral value: String) { reason = value }
    init(stringInterpolation: DefaultStringInterpolation) { reason = String(stringInterpolation: stringInterpolation) }
}
