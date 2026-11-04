import HeadphoneCore
import ExtensionProtocol
import Maestro

/// Unknown firmware actions retain their raw identity and message fields when another side changes.
enum GoogleGestures {
    static func action(_ value: MaestroPw_RegularActionTarget) -> String {
        switch value {
        case .actionTargetAncControl: return "noiseControl"
        case .actionTargetAssistantQuery: return "assistant"
        default: return "firmware:\(value.rawValue)"
        }
    }
    static func value(_ raw: MaestroPw_GestureControl) -> FeatureValue {
        .assignments(["left": action(raw.left.type.value), "right": action(raw.right.type.value)])
    }
    static func updating(_ assignments: [String: String], current: MaestroPw_GestureControl) throws -> MaestroPw_GestureControl {
        guard Set(assignments.keys) == ["left", "right"] else { throw IPCError.remote("Unsupported gesture") }
        var result = current
        for side in ["left", "right"] {
            let previous = side == "left" ? current.left.type.value : current.right.type.value
            let submitted = assignments[side]!
            if submitted == action(previous) { continue }
            let target: MaestroPw_RegularActionTarget
            switch submitted {
            case "noiseControl": target = .actionTargetAncControl
            case "assistant": target = .actionTargetAssistantQuery
            default: throw IPCError.remote("Unsupported gesture")
            }
            if side == "left" { result.left.type.value = target } else { result.right.type.value = target }
        }
        return result
    }
}
