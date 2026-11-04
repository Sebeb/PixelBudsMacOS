import AppKit
import SwiftUI

struct RaycastInstallView: View {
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
        guard let raycast = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.raycast.macos") else {
            failed = true
            status = "Raycast is not installed."
            return
        }
        guard let archive = Bundle.main.url(forResource: "PixelBudsBar", withExtension: "rayext")
                ?? Bundle.module.url(forResource: "PixelBudsBar", withExtension: "rayext") else {
            failed = true
            status = "The Raycast extension is missing from this app."
            return
        }
        installing = true
        status = nil
        Task {
            do {
                let directory = RaycastBridge.directory.appendingPathComponent("Raycast", isDirectory: true)
                let url = try await Task.detached {
                    try RaycastInstaller.prepare(archive: archive, directory: directory)
                }.value
                let configuration = NSWorkspace.OpenConfiguration()
                NSWorkspace.shared.open([url], withApplicationAt: raycast, configuration: configuration) { _, error in
                    DispatchQueue.main.async {
                        installing = false
                        failed = error != nil
                        status = error.map { "Could not open Raycast: \($0.localizedDescription)" }
                            ?? "Continue in Raycast. Import Extension must be enabled."
                    }
                }
            } catch {
                installing = false
                failed = true
                status = error.localizedDescription
            }
        }
    }
}
