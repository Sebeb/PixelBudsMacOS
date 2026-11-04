import AppKit
import SwiftUI
import HeadphoneCore

struct DeveloperDeviceCatalogView: View {
    @ObservedObject var model: ExtensionManagementModel
    @State private var query = ""
    @State private var source = "All"
    @State private var verification = "All"
    @State private var selection: String?
    @State private var sortOrder = [KeyPathComparator(\DeviceCatalogRow.manufacturer), KeyPathComparator(\DeviceCatalogRow.name)]

    private var filtered: [DeviceCatalogRow] {
        model.deviceRows.filter {
            $0.matches(query) && (source == "All" || $0.sourceLabel == source)
                && (verification == "All" || $0.profile.verification.displayName == verification)
        }.sorted(using: sortOrder)
    }

    private func artwork(_ row: DeviceCatalogRow, popup: Bool) -> some View {
        let hasComponentArtwork = row.profile.components.contains { (popup ? $0.popupArtwork : $0.menuBarArtwork) != nil }
        let components = hasComponentArtwork ? row.profile.components : []
        return HStack(spacing: 10) {
            if components.isEmpty {
                ProviderArtworkView(reference: popup ? row.profile.popupArtwork : row.profile.menuBarArtwork,
                                    bundle: row.bundle, size: popup ? 40 : 18)
            } else {
                ForEach(components, id: \.id) { component in
                    VStack(spacing: 2) {
                        ProviderArtworkView(reference: popup ? component.popupArtwork : component.menuBarArtwork,
                                            bundle: row.bundle, size: popup ? 40 : 18)
                        Text(component.name).font(.system(size: 9)).lineLimit(1)
                    }.accessibilityElement(children: .combine)
                }
            }
        }.padding(.vertical, 4)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search models, features, firmware", text: $query)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Search device catalog")
                Picker("Source", selection: $source) {
                    ForEach(["All", "Installed", "Disabled", "Available"], id: \.self) { Text($0) }
                }.frame(width: 170)
                Picker("Support", selection: $verification) {
                    Text("All").tag("All")
                    ForEach(Verification.allCases, id: \.rawValue) { Text($0.displayName).tag($0.displayName) }
                }.frame(width: 190)
            }.padding(16)
            Table(filtered, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Manufacturer", value: \.manufacturer).width(min: 95, ideal: 110)
                TableColumn("Model", value: \.name).width(min: 140, ideal: 180)
                TableColumn("Menu bar") { row in
                    artwork(row, popup: false)
                }.width(min: 110, ideal: 130)
                TableColumn("Popup") { row in
                    artwork(row, popup: true)
                }.width(min: 150, ideal: 170)
                TableColumn("Features") { row in
                    Text(row.featureNames.isEmpty ? "None declared" : row.featureNames)
                        .lineLimit(3).help(row.featureNames)
                }.width(min: 190, ideal: 280)
                TableColumn("Support") { Text($0.profile.verification.displayName) }.width(100)
                TableColumn("Source / version") { row in
                    VStack(alignment: .leading) {
                        Text("\(row.sourceLabel) · \(row.version.description)")
                        Text(row.providerName).font(.caption).foregroundStyle(.secondary)
                    }
                }.width(min: 130, ideal: 160)
                TableColumn("Firmware") { Text($0.profile.firmwareRange ?? "Not declared") }.width(min: 100, ideal: 130)
            }
            if let row = model.deviceRows.first(where: { $0.id == selection }) {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(row.name) · \(row.profile.id)").font(.headline)
                        Text("\(row.providerID) · \(row.version.description) · \(row.sourceLabel) · Firmware: \(row.profile.firmwareRange ?? "Not declared")")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(row.profile.features, id: \.id) { feature in
                            HStack(alignment: .top) {
                                Text(feature.name).frame(width: 180, alignment: .leading)
                                Text(feature.verification.displayName).frame(width: 100, alignment: .leading)
                                Text(feature.access.rawValue).frame(width: 90, alignment: .leading)
                                Text(([feature.id] + feature.requiresFeatures.map { "Requires \($0)" } + feature.choices.map(\.name)).joined(separator: " · "))
                                    .foregroundStyle(.secondary)
                            }.font(.caption).accessibilityElement(children: .combine)
                        }
                        ForEach(row.profile.inputs, id: \.id) { input in
                            Text("\(input.name) · \(input.verification.displayName) · \(input.prerequisites.joined(separator: ", "))").font(.caption)
                        }
                        HStack {
                            Text("Assistant remapping").frame(width: 180, alignment: .leading)
                            Text("Not implemented").foregroundStyle(.secondary)
                        }.font(.caption).accessibilityElement(children: .combine)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16).textSelection(.enabled)
                }.frame(height: 170)
            }
            HStack {
                Text("\(filtered.count) profiles").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("Offline metadata").font(.caption).foregroundStyle(.secondary)
            }.padding(12)
        }.frame(minWidth: 1000, minHeight: 480)
        .task { await model.reload() }
    }
}

@MainActor
final class DeveloperDeviceCatalogWindowController: NSWindowController {
    init(model: ExtensionManagementModel) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 680),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Device Catalog"
        let hosting = NSHostingView(rootView: DeveloperDeviceCatalogView(model: model))
        hosting.sizingOptions = []
        // Keep the table's intrinsic column and row sizes from resizing the window.
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 1320, height: 680))
        hosting.frame = content.bounds
        hosting.autoresizingMask = [.width, .height]
        content.addSubview(hosting)
        window.contentView = content
        window.setContentSize(NSSize(width: 1320, height: 680))
        window.minSize = NSSize(width: 1000, height: 480)
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }
    required init?(coder: NSCoder) { nil }
    func show() { window?.center(); showWindow(nil); window?.makeKeyAndOrderFront(nil) }
}
