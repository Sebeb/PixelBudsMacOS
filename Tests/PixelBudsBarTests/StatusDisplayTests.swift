import AppKit
import XCTest
import GoogleProvider
import HeadphoneCore
@testable import PixelBudsBar

final class StatusDisplayTests: XCTestCase {
    func testLiveNoiseModeRestoresBrightnessWithoutHeadEvents() {
        var snapshot = BudsViewModel.BudsSnapshot(model: .gen2, updatedAt: Date(),
            leftBattery: 90, leftCharging: false, rightBattery: 80, rightCharging: false,
            caseBattery: 70, caseChargingKnown: true, caseCharging: false,
            leftInCase: false, rightInCase: true, anc: .active,
            deviceName: "Pixel Buds Pro 2", supportsAdaptiveAnc: true)
        for earState: BudsViewModel.InEarState in [.unknown, .outOfEar, .inEar] {
            snapshot.leftInEar = earState
            for mode: NoiseMode in [.off, .active, .aware, .adaptive] {
                snapshot.anc = mode
                XCTAssertFalse(StatusDisplay.noiseIsDimmed(snapshot: snapshot))
            }
        }
        snapshot.leftInCase = true
        XCTAssertTrue(StatusDisplay.noiseIsDimmed(snapshot: snapshot))
        snapshot.leftInCase = false
        XCTAssertFalse(StatusDisplay.noiseIsDimmed(snapshot: snapshot))
        snapshot.anc = .unknown
        XCTAssertTrue(StatusDisplay.noiseIsDimmed(snapshot: snapshot))
        snapshot.anc = .active
        XCTAssertFalse(StatusDisplay.noiseIsDimmed(snapshot: snapshot))
        XCTAssertTrue(StatusDisplay.noiseIsDimmed(snapshot: nil))
    }

    func testDimmedNoiseKeepsItsSlotAndOnlyReducesNoiseOpacity() {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                for level: Int32 in [14, 80] {
                    let components = [StatusDisplay.Component(label: "Left", assetName: "PixelBudLeft", level: level)]
                    for mode in StatusBatteryMode.allCases {
                        for state: NoiseMode in [.off, .active, .aware, .adaptive] {
                            let normal = StatusDisplay.image(components: components, mode: mode,
                                                             noiseState: state, showNoiseIcon: true)
                            let dimmed = StatusDisplay.image(components: components, mode: mode,
                                                             noiseState: state, showNoiseIcon: true, noiseIsDimmed: true)
                            XCTAssertEqual(dimmed.size, normal.size)
                            XCTAssertEqual(dimmed.isTemplate, normal.isTemplate)
                            let a = NSBitmapImageRep(cgImage: normal.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
                            let b = NSBitmapImageRep(cgImage: dimmed.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
                            var noiseAlpha: CGFloat = 0
                            for x in 0..<a.pixelsWide {
                                let inNoiseSlot = CGFloat(x) / CGFloat(a.pixelsWide) * normal.size.width < StatusDisplay.noiseWidth
                                for y in 0..<a.pixelsHigh {
                                    let alpha = a.colorAt(x: x, y: y)!.alphaComponent
                                    XCTAssertEqual(b.colorAt(x: x, y: y)!.alphaComponent,
                                                   alpha * (inNoiseSlot ? 0.35 : 1), accuracy: 0.01)
                                    if inNoiseSlot { noiseAlpha += alpha }
                                }
                            }
                            XCTAssertGreaterThan(noiseAlpha, 0)
                        }
                    }
                }
            }
        }
    }

    func testHiddenDeviceIconsLeaveOnlyNoiseWithoutPlaceholderOrGap() {
        let components = [StatusDisplay.Component(label: "Left", assetName: "PixelBudLeft", level: 10)]
        for components in [components, []] {
            let image = StatusDisplay.image(components: components, mode: .percentage,
                                            noiseState: .active, showNoiseIcon: true, showDeviceIcons: false)
            XCTAssertEqual(image.size, NSSize(width: StatusDisplay.noiseWidth, height: StatusDisplay.imageHeight))
            XCTAssertTrue(image.isTemplate)
            let pixels = NSBitmapImageRep(cgImage: image.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
            XCTAssertTrue((0..<pixels.pixelsWide).contains { x in
                (0..<pixels.pixelsHigh).contains { y in pixels.colorAt(x: x, y: y)!.alphaComponent > 0 }
            })
        }
    }

    func testUnavailableComponentsAreOmittedAndEmptyStateUsesCase() {
        let remaining = StatusDisplay.components(left: 4, leftKnown: true, right: 80, rightKnown: true,
                                                caseLevel: 50, caseKnown: true,
                                                leftAvailable: false, rightAvailable: true, caseAvailable: false)
        XCTAssertEqual(remaining.map(\.label), ["Right"])
        let unavailable = StatusDisplay.components(left: 4, leftKnown: true, right: 80, rightKnown: true,
                                                  caseLevel: 50, caseKnown: true,
                                                  leftAvailable: false, rightAvailable: false, caseAvailable: false)
        XCTAssertTrue(unavailable.isEmpty)
        let fallback = StatusDisplay.image(components: unavailable, mode: .percentage,
                                           noiseState: .active, showNoiseIcon: true, noiseIsCurrent: false)
        let caseOnly = StatusDisplay.image(components: [StatusDisplay.Component(label: "Case", assetName: "Placeholder-Case", level: 50)],
                                           mode: .hidden, noiseState: nil, showNoiseIcon: false)
        XCTAssertEqual(fallback.size, NSSize(width: 22, height: 22))
        XCTAssertTrue(fallback.isTemplate)
        let a = NSBitmapImageRep(cgImage: fallback.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
        let b = NSBitmapImageRep(cgImage: caseOnly.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
        // The placeholder is the same case silhouette, without a battery slot.
        for x in 0..<a.pixelsWide {
            for y in 0..<a.pixelsHigh {
                XCTAssertEqual(a.colorAt(x: x, y: y)!.alphaComponent,
                               b.colorAt(x: x, y: y)!.alphaComponent, accuracy: 0.01)
            }
        }
    }

    func testRenderStatusFixturesWhenRequested() throws {
        guard let directory = ProcessInfo.processInfo.environment["STATUS_FIXTURE_DIRECTORY"] else { return }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        var rendered: [(String, Data)] = []
        for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: appearanceName)!.performAsCurrentDrawingAppearance {
                for model: PresentationModel in [.gen1, .gen2] {
                    for mode in StatusBatteryMode.allCases {
                        let components = StatusDisplay.components(left: 14, leftKnown: true, right: 80, rightKnown: true,
                                                                  caseLevel: 55, caseKnown: true, model: model)
                        let image = StatusDisplay.image(components: components, mode: mode, noiseState: .active, showNoiseIcon: true)
                        let preview = NSImage(size: NSSize(width: image.size.width * 4 + 16, height: 104))
                        preview.lockFocus()
                        (appearanceName == .darkAqua ? NSColor.black : NSColor.white).setFill()
                        NSRect(origin: .zero, size: preview.size).fill()
                        image.draw(in: NSRect(x: 8, y: 8, width: image.size.width * 4, height: image.size.height * 4))
                        preview.unlockFocus()
                        let bitmap = NSBitmapImageRep(cgImage: preview.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
                        let data = bitmap.representation(using: .png, properties: [:])!
                        let name = "\(model == .gen1 ? "Pro-" : "")\(appearanceName.rawValue)-\(mode.rawValue).png"
                        rendered.append((name, data))
                    }
                }
            }
        }
        for (name, data) in rendered {
            try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
        }
    }

    func testHideDisconnectedKeepsIconDuringReconnect() {
        for connection: BudsViewModel.ConnectionState in [.idle, .error("Unavailable")] {
            XCTAssertTrue(StatusDisplay.shouldHide(enabled: true, connection: connection))
            XCTAssertFalse(StatusDisplay.shouldHide(enabled: false, connection: connection))
        }
        for connection: BudsViewModel.ConnectionState in [.connecting, .connected] {
            XCTAssertFalse(StatusDisplay.shouldHide(enabled: true, connection: connection))
        }
    }

    func testCompositesUseNativeTemplateTintInBothAppearances() {
        for appearanceName in [NSAppearance.Name.darkAqua, .aqua] {
            NSAppearance(named: appearanceName)!.performAsCurrentDrawingAppearance {
                for mode in StatusBatteryMode.allCases {
                    let components = StatusDisplay.components(left: 70, leftKnown: true, right: nil, rightKnown: false,
                                                              caseLevel: nil, caseKnown: false)
                    let image = StatusDisplay.image(components: components, mode: mode,
                                                    noiseState: .active, showNoiseIcon: true)
                    XCTAssertTrue(image.isTemplate)
                    XCTAssertNotNil(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
                }
            }
        }
    }

    func testNoisePreferenceReservesOnlyKnownEnabledModeSlot() {
        for mode in StatusBatteryMode.allCases {
            let components = StatusDisplay.components(left: 70, leftKnown: true, right: nil, rightKnown: false,
                                                      caseLevel: nil, caseKnown: false)
            let baseline = StatusDisplay.image(components: components, mode: mode,
                                               noiseState: nil, showNoiseIcon: false).size.width
            for state: NoiseMode in [.off, .active, .aware, .adaptive] {
                XCTAssertEqual(StatusDisplay.image(components: components, mode: mode,
                                                   noiseState: state, showNoiseIcon: false).size.width, baseline)
                XCTAssertEqual(StatusDisplay.image(components: components, mode: mode,
                                                   noiseState: state, showNoiseIcon: true).size.width, baseline + StatusDisplay.noiseWidth)
            }
            XCTAssertEqual(StatusDisplay.image(components: components, mode: mode,
                                               noiseState: nil, showNoiseIcon: true).size.width, baseline)
        }
    }

    func testRenderedSymbolsExist() {
        let components = StatusDisplay.components(left: 10, leftKnown: true, right: 20, rightKnown: true,
                                                  caseLevel: 30, caseKnown: true)
        for component in components {
            let image = StatusDisplay.componentImage(named: component.assetName)
            XCTAssertNotNil(image, component.assetName)
            XCTAssertTrue(image?.isValid == true, component.assetName)
            XCTAssertTrue(image?.isTemplate == true, component.assetName)
            XCTAssertEqual(image?.size, NSSize(width: 18, height: 18))
            let raster = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            XCTAssertNotNil(raster, component.assetName)
            if let raster {
                let bitmap = NSBitmapImageRep(cgImage: raster)
                var opaquePixels = 0
                for x in 0..<bitmap.pixelsWide {
                    for y in 0..<bitmap.pixelsHigh where bitmap.colorAt(x: x, y: y)!.alphaComponent > 0.8 {
                        opaquePixels += 1
                    }
                }
                XCTAssertGreaterThan(opaquePixels, 10, component.assetName)
            }
        }
    }

    func testUnknownTelemetryDoesNotInventComponents() {
        XCTAssertEqual(StatusDisplay.components(left: 50, leftKnown: false, right: 50, rightKnown: false,
                                               caseLevel: 50, caseKnown: false), [])
    }

    func testKnownEmptyBatteryIsVisibleInPhysicalOrder() {
        let components = StatusDisplay.components(left: 0, leftKnown: true, right: 70, rightKnown: true,
                                                  caseLevel: 55, caseKnown: true)
        XCTAssertEqual(components.map(\.label), ["Left", "Case", "Right"])
        XCTAssertEqual(components.map(\.level), [0, 55, 70])
    }

    func testSingleComponentAndMissingCase() {
        let components = StatusDisplay.components(left: nil, leftKnown: false, right: 42, rightKnown: true,
                                                  caseLevel: nil, caseKnown: false)
        XCTAssertEqual(components.map(\.assetName), ["Placeholder-Left"])
    }

    func testProviderComponentArtworkIsUsedWithoutManufacturerSwitches() {
        let context = SessionContext(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture")
        let profile = ModelProfile(id: "headset", manufacturer: "Fixture", name: "Headset", verification: .untested,
            components: [.init(id: "headset", role: .headset, name: "Headset", menuBarArtwork: .init(path: "icon.svg", isTemplate: true, accessibilityLabel: "Headset"))], features: [])
        let snapshot = DeviceSnapshot(context: context, profile: profile, revision: 1,
            components: [.init(id: "headset", batteryPercent: 0)])
        let components = StatusDisplay.components(snapshot: snapshot, resourcesURL: URL(fileURLWithPath: "/fixture"))
        XCTAssertEqual(components.map(\.label), ["Headset"])
        XCTAssertEqual(components.map(\.level), [0])
        XCTAssertEqual(components.map(\.assetName), ["/fixture/icon.svg"])
        XCTAssertTrue(StatusDisplay.componentImage(named: "missing")?.isTemplate == true)
    }

    func testSharedNoiseModeMappingAndSVGRendering() {
        let expected: [(NoiseMode, String)] = [
            (.off, "NoiseOff"), (.active, "NoiseCancellation"),
            (.aware, "NoiseTransparency"), (.adaptive, "NoiseAdaptive")
        ]
        for (mode, name) in expected {
            XCTAssertEqual(NoiseControlIcon.assetName(for: mode), name)
            let image = NoiseControlIcon.image(for: mode)!
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size, NSSize(width: 18, height: 18))
            let raster = image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
            let bitmap = NSBitmapImageRep(cgImage: raster)
            let opaquePixels = (0..<bitmap.pixelsWide).reduce(0) { count, x in
                count + (0..<bitmap.pixelsHigh).filter { bitmap.colorAt(x: x, y: $0)!.alphaComponent > 0.5 }.count
            }
            XCTAssertGreaterThan(opaquePixels, 10, name)
        }
        XCTAssertNil(NoiseControlIcon.image(for: nil))
        XCTAssertNil(NoiseControlIcon.assetName(for: .init(id: "vendor.unknown", name: "Unknown", category: "unknown")))
    }
}

final class DeviceDisplayStateTests: XCTestCase {
    func testUnknownUpdatesRetainKnownZeroAndNoiseMode() {
        var state = BudsDisplayState(deviceID: "A", deviceName: "Buds", model: .gen1)
        state.update(left: 0, right: 70, caseLevel: 60, anc: .active)
        state.update(left: nil, right: nil, caseLevel: nil, anc: .unknown)
        XCTAssertEqual(state.leftBattery, 0)
        XCTAssertEqual(state.rightBattery, 70)
        XCTAssertEqual(state.caseBattery, 60)
        XCTAssertEqual(state.anc, .active)
        state.update(left: 12, right: nil, caseLevel: nil, anc: .init(id: "vendor.unknown", name: "Unknown", category: "unknown"))
        XCTAssertEqual(state.leftBattery, 12)
        XCTAssertEqual(state.anc, .active)
    }

    func testPersistenceIsScopedToDeviceIdentity() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defer { defaults.removeObject(forKey: BudsDisplayState.cacheKey) }
        var a = BudsDisplayState(deviceID: "A", deviceName: "First", model: .gen1)
        a.update(left: 0, right: nil, caseLevel: nil, anc: .aware)
        a.save(defaults: defaults)
        XCTAssertNil(BudsDisplayState.load(deviceID: "B", defaults: defaults))
        let b = BudsDisplayState(deviceID: "B", deviceName: "Second", model: .gen2)
        b.save(defaults: defaults)
        XCTAssertEqual(BudsDisplayState.load(deviceID: "A", defaults: defaults), a)
        XCTAssertEqual(BudsDisplayState.load(deviceID: "B", defaults: defaults), b)
    }

    func testCurrentAvailabilityWinsOverRetainedValues() {
        XCTAssertEqual(BudsDisplayState.status(connected: false, batteryKnown: true, charging: true, inCase: true), .disconnected)
        XCTAssertEqual(BudsDisplayState.status(connected: true, batteryKnown: false, charging: true), .disconnected)
        XCTAssertEqual(BudsDisplayState.status(connected: true, batteryKnown: true, charging: true, inCase: true), .chargingInCase)
        XCTAssertEqual(BudsDisplayState.status(connected: true, batteryKnown: true, charging: true), .charging)
        XCTAssertEqual(BudsDisplayState.status(connected: true, batteryKnown: true, charging: false, inCase: true), .inCase)
        XCTAssertEqual(BudsDisplayState.status(connected: true, batteryKnown: true, charging: false, inEar: true), .inEar)
        XCTAssertEqual(BudsDisplayState.status(connected: true, batteryKnown: true, charging: false), .connected)
    }

    func testStrictRedThresholdAndHorizontalGeometry() {
        XCTAssertTrue(StatusDisplay.warns(level: 0))
        XCTAssertTrue(StatusDisplay.warns(level: 14))
        XCTAssertFalse(StatusDisplay.warns(level: 15))
        let bar = StatusDisplay.horizontalBarRect(at: 0)
        XCTAssertLessThanOrEqual(bar.maxY, 4)
        XCTAssertLessThanOrEqual(bar.maxX, StatusDisplay.iconWidth)
        let components = StatusDisplay.components(left: 14, leftKnown: true, right: 15, rightKnown: true, caseLevel: nil, caseKnown: false)
        XCTAssertFalse(StatusDisplay.image(components: components, mode: .horizontalBar, noiseState: .active, showNoiseIcon: true).isTemplate)
        XCTAssertEqual(StatusDisplay.image(components: components, mode: .horizontalBar, noiseState: nil, showNoiseIcon: false).size, NSSize(width: 48, height: 22))
    }

    func testRedTargetsBatteryWhenVisibleAndIconWhenHiddenWithNoiseOnLeft() {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                let components = StatusDisplay.components(left: 14, leftKnown: true, right: 80, rightKnown: true,
                                                          caseLevel: nil, caseKnown: false)
                for mode in StatusBatteryMode.allCases {
                    let image = StatusDisplay.image(components: components, mode: mode,
                                                    noiseState: .active, showNoiseIcon: true)
                    let single = StatusDisplay.image(components: [components[0]], mode: mode,
                                                     noiseState: .active, showNoiseIcon: true)
                    let bitmap = NSBitmapImageRep(cgImage: image.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
                    var warningPixels = 0
                    for x in 0..<bitmap.pixelsWide {
                        for y in 0..<bitmap.pixelsHigh {
                            let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                            if color.alphaComponent > 0.5 && color.redComponent > color.greenComponent + 0.2 {
                                warningPixels += 1
                                let imageX = CGFloat(x) / CGFloat(bitmap.pixelsWide) * image.size.width
                                let imageY = CGFloat(bitmap.pixelsHigh - 1 - y) / CGFloat(bitmap.pixelsHigh) * image.size.height
                                XCTAssertGreaterThanOrEqual(imageX, StatusDisplay.noiseWidth)
                                XCTAssertLessThan(imageX, single.size.width)
                                switch mode {
                                case .hidden:
                                    XCTAssertLessThan(imageX, StatusDisplay.noiseWidth + StatusDisplay.iconWidth)
                                case .verticalBar, .percentage:
                                    XCTAssertGreaterThanOrEqual(imageX, StatusDisplay.noiseWidth + StatusDisplay.iconWidth)
                                case .horizontalBar:
                                    XCTAssertLessThan(imageY, 4.5)
                                }
                            }
                        }
                    }
                    XCTAssertGreaterThan(warningPixels, 5, "\(mode)")
                }
            }
        }
    }

    func testModelDetectionAndDistinctGenerationAssets() {
        XCTAssertEqual(providerModel(productID: 0x3005).displayName, "Pixel Buds Pro 2")
        XCTAssertEqual(providerModel(productID: 0x3004).displayName, "Pixel Buds Pro")
        XCTAssertEqual(providerModel(productID: nil), .unknown)
        let components = StatusDisplay.components(left: 40, leftKnown: true, right: 50, rightKnown: true, caseLevel: nil, caseKnown: false, model: .gen1)
        XCTAssertEqual(components.map(\.assetName), ["Placeholder-Right", "Placeholder-Left"])
        for component in components {
            XCTAssertNotNil(StatusDisplay.componentImage(named: component.assetName)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
    }
}

private func providerModel(productID: Int?) -> PresentationModel {
    guard let productID else { return .unknown }
    let identity = DeviceIdentity(id: "fixture", name: "Personal name", manufacturerID: "00e0", productID: String(format: "%04x", productID))
    guard let rule = GoogleProfiles.manifest.matchingRules.first(where: { $0.matches(identity) }),
          let profile = GoogleProfiles.manifest.models.first(where: { $0.id == rule.modelID }) else { return .unknown }
    return PresentationModel(profile: profile)
}
