import CoreBluetooth

public enum BluetoothAuthorization: Equatable, Sendable {
    case notDetermined, allowed, denied, restricted

    public static func requireAllowed(read: () -> Self = current) throws {
        guard read() == .allowed else { throw BluetoothAccessRequired() }
    }

    /// Reading authorization does not construct an IOBluetooth coordinator or request access.
    public static func current() -> Self {
        switch CBManager.authorization {
        case .allowedAlways: return .allowed
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .restricted
        }
    }
}

public struct BluetoothAccessRequired: Error {}
