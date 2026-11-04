import Foundation

/// The wire names are shared with the bundled Raycast extension.
enum RaycastCommand: String, CaseIterable {
    case noiseCancellation = "noise-cancellation"
    case transparency
    case off
    case adaptive
    case ringBoth = "ring-both"
    case ringLeft = "ring-left"
    case ringRight = "ring-right"
    case stopRinging = "stop-ringing"

    var isRing: Bool {
        switch self {
        case .ringBoth, .ringLeft, .ringRight, .stopRinging: return true
        default: return false
        }
    }
}

struct RaycastCommandError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
