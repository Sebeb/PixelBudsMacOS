import MaestroIOBluetooth

enum GesturePreferences {
    static func showsHoldActions(touchControls: Bool?) -> Bool {
        touchControls == true
    }

    static func showsNoiseCycle(touchControls: Bool?, gestures: MaestroPw_GestureControl?) -> Bool {
        guard showsHoldActions(touchControls: touchControls), let gestures else { return false }
        return gestures.left.type.value == .actionTargetAncControl
            || gestures.right.type.value == .actionTargetAncControl
    }

    static func supportedModes(adaptive: Bool) -> [MaestroPw_AncState] {
        adaptive ? [.active, .off, .aware, .adaptive] : [.active, .off, .aware]
    }

    static func keyPath(for mode: MaestroPw_AncState) -> WritableKeyPath<MaestroPw_AncrGestureLoop, Bool> {
        switch mode {
        case .active: return \.active
        case .off: return \.off
        case .aware: return \.aware
        case .adaptive: return \.adaptive
        default: preconditionFailure("Unsupported gesture cycle mode")
        }
    }

    static func canDeselect(_ mode: MaestroPw_AncState, in loop: MaestroPw_AncrGestureLoop, adaptive: Bool) -> Bool {
        !loop[keyPath: keyPath(for: mode)] || supportedModes(adaptive: adaptive)
            .filter { loop[keyPath: keyPath(for: $0)] }.count > 2
    }

    static func updating(_ loop: MaestroPw_AncrGestureLoop, mode: MaestroPw_AncState,
                         enabled: Bool, adaptive: Bool) -> MaestroPw_AncrGestureLoop? {
        guard supportedModes(adaptive: adaptive).contains(mode),
              enabled || canDeselect(mode, in: loop, adaptive: adaptive) else { return nil }
        var result = loop
        result[keyPath: keyPath(for: mode)] = enabled
        return result
    }
}
