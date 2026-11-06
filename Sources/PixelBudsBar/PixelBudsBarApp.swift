import AppKit

@main
@MainActor
struct PixelBudsBarApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        // NSApplication holds its delegate weakly. Keep the host owner alive
        // for the full event loop without introducing a placeholder scene.
        withExtendedLifetime(delegate) {
            application.run()
        }
    }
}
