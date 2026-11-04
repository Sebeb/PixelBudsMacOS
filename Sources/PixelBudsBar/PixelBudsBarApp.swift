import SwiftUI

@main
struct PixelBudsBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        PixelBudsMenuBar(delegate: delegate)
    }
}

private struct PixelBudsMenuBar: Scene {
    @ObservedObject var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra(isInserted: Binding(get: { delegate.statusIsInserted },
                                        set: delegate.setStatusInserted)) {
            MenuBarPopup(delegate: delegate)
        } label: {
            StatusItemLabel(delegate: delegate)
        }
        .menuBarExtraStyle(.window)
        .commands {
            CommandMenu("Developer") {
                Button("Device Catalog…") { delegate.extensionHost.showCatalog() }
            }
        }
    }
}

private struct StatusItemLabel: View {
    @ObservedObject var delegate: AppDelegate
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(nsImage: delegate.statusImage)
            .accessibilityLabel(delegate.statusDescription)
            .help(delegate.statusDescription)
            .onChange(of: colorScheme, initial: true) {
                delegate.setStatusAppearance(colorScheme)
            }
    }
}

private struct MenuBarPopup: View {
    let delegate: AppDelegate
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        BudsPopoverView(model: delegate.model, bluetoothAccess: delegate.bluetoothAccess, checkForUpdates: delegate.checkForUpdates)
            .onAppear { delegate.dismissPopup = { dismiss() } }
            .onDisappear { delegate.dismissPopup = nil }
    }
}
