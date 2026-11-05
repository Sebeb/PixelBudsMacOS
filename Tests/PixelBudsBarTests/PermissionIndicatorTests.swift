import AppKit
import BluetoothIO
import SwiftUI
import XCTest
@testable import PixelBudsBar

@MainActor
final class PermissionIndicatorTests: XCTestCase {
    func testPermissionWarningClearsOnlyWhenAccessIsAllowed() {
        var authorization = BluetoothAuthorization.notDetermined
        let access = BluetoothAccess(read: { authorization }, request: { _ in })
        access.refresh()
        XCTAssertTrue(access.needsPermission)
        access.allow()
        XCTAssertEqual(access.state, .requesting)
        XCTAssertTrue(access.needsPermission)
        for value in [BluetoothAuthorization.denied, .restricted] {
            authorization = value
            access.refresh()
            XCTAssertTrue(access.needsPermission)
        }
        authorization = .allowed
        access.refresh()
        XCTAssertFalse(access.needsPermission)
    }

    func testBadgeStaysRedAndVisibleWhenDeviceIconsAreHidden() throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                let warning = StatusDisplay.image(components: [], mode: .hidden,
                    noiseState: nil, showNoiseIcon: false, showDeviceIcons: false, permissionRequired: true)
                XCTAssertFalse(warning.isTemplate)
                XCTAssertEqual(warning.size, NSSize(width: 22, height: 22))
                let bitmap = NSBitmapImageRep(data: warning.tiffRepresentation!)!
                var redPixels = 0
                for x in 0..<bitmap.pixelsWide {
                    for y in 0..<bitmap.pixelsHigh {
                        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                        if color.alphaComponent > 0.8 && color.redComponent > 0.7 && color.greenComponent < 0.5 && color.blueComponent < 0.5 { redPixels += 1 }
                    }
                }
                XCTAssertGreaterThan(redPixels, 5)
                let normal = StatusDisplay.image(components: [], mode: .hidden, noiseState: nil, showNoiseIcon: false)
                XCTAssertTrue(normal.isTemplate)
            }
        }
    }

    func testNativePermissionWarnings() async throws {
        guard let output = ProcessInfo.processInfo.environment["PERMISSION_EVIDENCE"] else {
            throw XCTSkip("Set PERMISSION_EVIDENCE for native permission fixtures")
        }
        _ = NSApplication.shared
        var controllers: [BluetoothAccess] = []
        for authorization in [BluetoothAuthorization.notDetermined, .denied, .restricted] {
            let access = BluetoothAccess(read: { authorization }, request: { _ in })
            access.refresh()
            controllers.append(access)
        }
        let pending = BluetoothAccess(read: { .notDetermined }, request: { _ in })
        pending.allow()
        controllers.insert(pending, at: 1)
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        for dark in [false, true] {
            let content = VStack(spacing: 0) {
                HStack {
                    Image(nsImage: StatusDisplay.image(components: [], mode: .hidden, noiseState: nil,
                        showNoiseIcon: false, permissionRequired: true))
                    Spacer()
                }.padding(12)
                ForEach(controllers.indices, id: \.self) { index in
                    BluetoothAccessView(access: controllers[index])
                }
            }.frame(width: 360).background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 400),
                styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            try await Task.sleep(for: .milliseconds(200))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: "\(output)/permission-\(dark ? "dark" : "light").png"))
            window.close()
        }
    }
}
