import SwiftUI

@main
struct PixelBudsBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings {
            // The delegate owns the existing settings window and its connection ticket.
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    NotificationCenter.default.post(name: .openPixelBudsSettings, object: nil)
                }
                .keyboardShortcut(",")
            }
            CommandMenu("Developer") {
                Button("Device Catalog…") { delegate.extensionHost.showCatalog() }
            }
        }
    }
}
