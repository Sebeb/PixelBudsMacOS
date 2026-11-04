import AppKit
import XCTest
@testable import PixelBudsBar

final class StatusDisplayTests: XCTestCase {
    func testRenderedSymbolsExist() {
        let components = StatusDisplay.components(left: 10, leftKnown: true, right: 20, rightKnown: true,
                                                  caseLevel: 30, caseKnown: true)
        let names = components.map(\.symbol) + ["headphones"] +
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
        XCTAssertEqual(components.map(\.symbol), ["earbud.right"])
    }

    func testEveryNoiseModeHasDistinctSymbol() {
        let names = [StatusDisplay.noiseSymbol(.off), StatusDisplay.noiseSymbol(.active),
                     StatusDisplay.noiseSymbol(.aware), StatusDisplay.noiseSymbol(.adaptive)]
        XCTAssertEqual(Set(names.compactMap { $0 }).count, 4)
        XCTAssertNil(StatusDisplay.noiseSymbol(nil))
    }
}
