import SwiftUI
import UniformTypeIdentifiers

struct ProviderExtensionsView: View {
    @ObservedObject var model: ExtensionManagementModel
    @State private var installedOnly = false
    @State private var importing = false
    @State private var removing: ProviderLibraryRow?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Extensions", selection: $installedOnly) {
                    Text("Available").tag(false)
                    Text("Installed").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                Spacer()
                Button("Install from File…") { importing = true }.disabled(model.isBusy)
            }
            if let error = model.errorMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(error).textSelection(.enabled)
                    Spacer()
                    Button("Dismiss") { model.clearError() }
                }.accessibilityElement(children: .combine)
            }
            if let label = model.operationLabel {
                HStack { ProgressView().controlSize(.small); Text(label) }
            }
            List {
                ForEach(model.rows.filter { !installedOnly || $0.isInstalled }) { row in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.manifest.name).font(.headline)
                                Text("\(row.manifest.publisherID) · \(row.manifest.version.description) · \(row.status)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if row.isInstalled {
                                Button(row.isEnabled ? "Disable" : "Enable") {
                                    Task { await model.setEnabled(!row.isEnabled, id: row.id) }
                                }
                                Menu {
                                    if row.record?.previousVersion != nil {
                                        Button("Restore Previous Version") { Task { await model.rollback(id: row.id) } }
                                    }
                                    Button("Uninstall…", role: .destructive) { removing = row }
                                } label: { Image(systemName: "ellipsis.circle") }
                                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Manage \(row.manifest.name)")
                            }
                            if let candidate = row.available, !row.isInstalled || row.updateAvailable {
                                Button(row.isInstalled ? "Update to \(candidate.manifest.version.description)" : "Install") {
                                    Task { await model.installAvailable(candidate) }
                                }.disabled(!model.canInstall(candidate))
                            }
                        }
                        Text(row.manifest.models.map(\.name).joined(separator: ", "))
                            .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }.padding(.vertical, 8).disabled(model.isBusy)
                }
                if model.rows.filter({ !installedOnly || $0.isInstalled }).isEmpty {
                    Text(installedOnly ? "No installed extensions" : "No available extensions").foregroundStyle(.secondary)
                }
            }
        }
        .padding(20).frame(minWidth: 560, minHeight: 360)
        .task { await model.reload() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.applicationBundle]) { result in
            switch result {
            case .success(let url): Task {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                await model.install(from: url)
            }
            case .failure(let error): model.report(error)
            }
        }
        .confirmationDialog("Uninstall \(removing?.manifest.name ?? "extension")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                if let row = removing {
                    Button("Uninstall", role: .destructive) { Task { await model.uninstall(id: row.id) }; removing = nil }
                }
                Button("Cancel", role: .cancel) { removing = nil }
            } message: {
                Text("Removes support for \(removing?.manifest.models.map(\.name).joined(separator: ", ") ?? ""). Device history and preferences are retained.")
            }
    }
}
