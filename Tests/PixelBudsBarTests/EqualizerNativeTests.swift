import AppKit
import SwiftUI
import XCTest
import HeadphoneCore
@testable import PixelBudsBar

@MainActor
final class EqualizerNativeTests: XCTestCase {
    private func bands(_ count: Int, known: Bool) -> [EQBandDescriptor] {
        let frequencies: [Double] = count == 5 ? [400, 1000, 2500, 6300, 16000] : [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
        return (0..<count).map { index in
            let frequency = frequencies[index]
            let name = known ? (frequency >= 1000 ? "\((frequency / 1000).formatted())k" : frequency.formatted()) : ["Low bass", "Bass", "Mid", "Treble", "Upper treble"][index % 5]
            return .init(id: "b\(index)", name: name, frequencyHz: known ? frequency : nil,
                gain: .init(minimum: -10, maximum: 10, step: 1, unit: known ? "step" : "dB"))
        }
    }

    func testNativeEqualizerFixtures() throws {
        guard let directory = ProcessInfo.processInfo.environment["EQ_NATIVE_EVIDENCE"] else {
            throw XCTSkip("Set EQ_NATIVE_EVIDENCE for native EQ rendering and interactions")
        }
        _ = NSApplication.shared
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        for (name, count, known) in [("google", 5, false), ("sony5", 5, true), ("sony10", 10, true), ("samsung", 0, false)] {
            let bands = count > 0 ? bands(count, known: known) : []
            let gains = Dictionary(uniqueKeysWithValues: bands.enumerated().map { ($0.element.id, known ? [10.0, -4, 6, -10, 3][$0.offset % 5] : 0.0) })
            let descriptor = FeatureDescriptor(id: CommonFeature.equalizer, name: "Equalizer", verification: .experimental,
                access: .readWrite, editor: .equalizer, choices: [.init(id: "flat", name: "Flat"), .init(id: "bright", name: "Bright")], eqBands: bands)
            for dark in [false, true] {
                let content = VStack(alignment: .leading, spacing: 16) {
                    Text("Equalizer").font(.headline)
                    NativeFeatureEditor(descriptor: descriptor,
                        state: .init(id: descriptor.id, value: bands.isEmpty ? .choice("bright") : .equalizer(gains), availability: .ready),
                        connected: true) { _ in }
                    if known {
                        Divider()
                        NativeFeatureEditor(descriptor: .init(id: "bass", name: "Clear Bass", verification: .experimental, access: .readWrite,
                            editor: .number, range: .init(minimum: -10, maximum: 10, step: 1, unit: "step")),
                            state: .init(id: "bass", value: .number(2), availability: .ready), connected: true) { _ in }
                    }
                }.padding(20).frame(width: 560).background(Color(nsColor: .windowBackgroundColor))
                let host = NSHostingView(rootView: content)
                let window = makeWindow(host, dark: dark)
                defer { window.close() }
                pump()
                let capture = Process()
                capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), "\(directory)/\(name)-\(dark ? "dark" : "light").png"]
                try capture.run(); capture.waitUntilExit()
                XCTAssertEqual(capture.terminationStatus, 0)
                window.close()
            }
        }
    }

    private func makeWindow<V: View>(_ host: NSHostingView<V>, dark: Bool) -> NSWindow {
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.title = "Equalizer fixture"
        window.contentView = host
        window.center(); window.makeKeyAndOrderFront(nil); window.orderFrontRegardless()
        return window
    }
    private func pump() { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
}
