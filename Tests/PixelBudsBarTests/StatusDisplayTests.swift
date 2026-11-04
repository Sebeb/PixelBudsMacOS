import AppKit
import XCTest
@testable import PixelBudsBar

final class StatusDisplayTests: XCTestCase {
    func testColoredDotCompositeAdaptsGlyphToAppearance() {
        for (appearanceName, expectsLightGlyph) in [(NSAppearance.Name.darkAqua, true), (.aqua, false)] {
            let appearance = NSAppearance(named: appearanceName)!
            appearance.performAsCurrentDrawingAppearance {
                let components = StatusDisplay.components(left: 70, leftKnown: true, right: nil, rightKnown: false,
                                                          caseLevel: nil, caseKnown: false)
                let image = StatusDisplay.image(components: components, mode: .hidden, noiseSymbol: nil, dot: .systemBlue)
                XCTAssertFalse(image.isTemplate)
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width),
                                              pixelsHigh: 18, bitsPerSample: 8, samplesPerPixel: 4,
                                              hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                              bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
                image.draw(in: NSRect(origin: .zero, size: image.size))
                NSGraphicsContext.restoreGraphicsState()
                var brightness: [CGFloat] = []
                for x in 0..<18 {
                    for y in 0..<18 {
                        let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                        if color.alphaComponent > 0.8 {
                            brightness.append((color.redComponent + color.greenComponent + color.blueComponent) / 3)
                        }
                    }
                }
                XCTAssertFalse(brightness.isEmpty)
                let average = brightness.reduce(0, +) / CGFloat(max(1, brightness.count))
                if expectsLightGlyph { XCTAssertGreaterThan(average, 0.7) }
                else { XCTAssertLessThan(average, 0.3) }
            }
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
        let names = ["headphones", "exclamationmark.circle"] +
            [StatusDisplay.noiseSymbol(.off), StatusDisplay.noiseSymbol(.active),
             StatusDisplay.noiseSymbol(.aware), StatusDisplay.noiseSymbol(.adaptive)].compactMap { $0 }
        for name in names {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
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
        XCTAssertEqual(components.map(\.assetName), ["PixelBudRight"])
    }

    func testEveryNoiseModeHasDistinctSymbol() {
        let names = [StatusDisplay.noiseSymbol(.off), StatusDisplay.noiseSymbol(.active),
                     StatusDisplay.noiseSymbol(.aware), StatusDisplay.noiseSymbol(.adaptive)]
        XCTAssertEqual(Set(names.compactMap { $0 }).count, 4)
        XCTAssertNil(StatusDisplay.noiseSymbol(nil))
    }
}
