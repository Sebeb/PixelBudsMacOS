import AppKit
import BluetoothIO
import CoreBluetooth
import SwiftUI

@MainActor
final class BluetoothAccess: NSObject, ObservableObject, CBCentralManagerDelegate {
    enum State: Equatable { case notDetermined, requesting, allowed, denied, restricted }
    @Published private(set) var state: State = .notDetermined
    var needsPermission: Bool { state != .allowed }
    private let read: () -> BluetoothAuthorization
    private let request: ((@escaping () -> Void) -> Void)?
    private var central: CBCentralManager?
    var changed: ((Bool) -> Void)?

    // Initialization is inert, including when test delegates construct their model.
    init(read: @escaping () -> BluetoothAuthorization = BluetoothAuthorization.current,
         request: ((@escaping () -> Void) -> Void)? = nil) {
        self.read = read; self.request = request
    }
    func refresh() {
        let next: State
        switch read() {
        case .notDetermined: next = state == .requesting ? .requesting : .notDetermined
        case .allowed: next = .allowed
        case .denied: next = .denied
        case .restricted: next = .restricted
        }
        state = next
        changed?(next == .allowed)
    }
    func allow() {
        guard state == .notDetermined else { return }
        refresh()
        guard state == .notDetermined else { return }
        beginRequest()
    }
    func retry() {
        guard state == .requesting else { return }
        refresh()
        guard state == .requesting else { return }
        beginRequest()
    }
    private func beginRequest() {
        state = .requesting
        if let request { request { [weak self] in self?.refresh() } }
        else { central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false]) }
    }
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor [weak self] in self?.refresh() }
    }
    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
    }
}

struct BluetoothAccessView: View {
    @ObservedObject var access: BluetoothAccess
    var body: some View {
        if access.needsPermission {
            HStack {
                switch access.state {
                case .notDetermined:
                    Label("Bluetooth Access", systemImage: "lock")
                    Spacer()
                    Button("Allow Bluetooth", action: access.allow)
                case .requesting:
                    ProgressView().controlSize(.small)
                    Text("Waiting for Bluetooth Permission")
                    Spacer()
                    Button("Try Again", action: access.retry)
                case .denied:
                    Text("Bluetooth Access Denied")
                    Spacer()
                    Button("Open Privacy Settings", action: access.openPrivacySettings)
                case .restricted: Text("Bluetooth Access Restricted")
                case .allowed: EmptyView()
                }
            }
            .foregroundStyle(.red)
            .tint(.red)
            .padding(12)
            .background(.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.red.opacity(0.35)))
            .padding(12)
        }
    }
}
