import SwiftUI

struct RaycastInstallView: View {
    let supportsAdaptive: Bool
    @State private var status: String?
    @State private var failed = false
    @State private var installing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Raycast extension")
                Spacer()
                Button("Install…", action: install)
                    .disabled(installing)
            }
            if let status {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(failed ? Color.red : Color.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func install() {
        installing = true
        status = nil
        Task {
            do {
                try await RaycastExtensionSync.shared.install(supportsAdaptive: supportsAdaptive)
                installing = false
                failed = false
                status = "Continue in Raycast. Import Extension must be enabled."
            } catch {
                installing = false
                failed = true
                status = error.localizedDescription
            }
        }
    }
}
