import XCTest
import MaestroIOBluetooth
@testable import PixelBudsBar

final class GesturePreferencesTests: XCTestCase {
    func testCycleVisibilityRequiresTouchAndEitherNoiseControlGesture() {
        var gestures = MaestroPw_GestureControl()
        gestures.left.type.value = .actionTargetAssistantQuery
        gestures.right.type.value = .actionTargetAssistantQuery
        XCTAssertFalse(GesturePreferences.showsNoiseCycle(touchControls: true, gestures: gestures))
        for side in [\MaestroPw_GestureControl.left, \.right] {
            var noiseGestures = gestures
            noiseGestures[keyPath: side].type.value = .actionTargetAncControl
            XCTAssertTrue(GesturePreferences.showsNoiseCycle(touchControls: true, gestures: noiseGestures))
            XCTAssertFalse(GesturePreferences.showsNoiseCycle(touchControls: false, gestures: noiseGestures))
            XCTAssertFalse(GesturePreferences.showsNoiseCycle(touchControls: nil, gestures: noiseGestures))
        }
        XCTAssertFalse(GesturePreferences.showsNoiseCycle(touchControls: true, gestures: nil))
        XCTAssertFalse(GesturePreferences.showsHoldActions(touchControls: nil))
        XCTAssertFalse(GesturePreferences.showsHoldActions(touchControls: false))
        XCTAssertTrue(GesturePreferences.showsHoldActions(touchControls: true))
    }

    func testAllCycleSelectionsPreserveMinimumWithoutCountingUnsupportedAdaptive() {
        for adaptive in [false, true] {
            let supported = GesturePreferences.supportedModes(adaptive: adaptive)
            for mask in 0..<16 {
                var loop = MaestroPw_AncrGestureLoop()
                for (index, mode) in [MaestroPw_AncState.active, .off, .aware, .adaptive].enumerated() {
                    loop[keyPath: GesturePreferences.keyPath(for: mode)] = mask & (1 << index) != 0
                }
                let selected = supported.filter { loop[keyPath: GesturePreferences.keyPath(for: $0)] }.count
                for mode in supported {
                    let removal = GesturePreferences.updating(loop, mode: mode, enabled: false, adaptive: adaptive)
                    let wasSelected = loop[keyPath: GesturePreferences.keyPath(for: mode)]
                    if wasSelected && selected <= 2 {
                        XCTAssertNil(removal)
                    } else {
                        XCTAssertNotNil(removal)
                        XCTAssertFalse(removal![keyPath: GesturePreferences.keyPath(for: mode)])
                    }
                    let addition = GesturePreferences.updating(loop, mode: mode, enabled: true, adaptive: adaptive)!
                    XCTAssertTrue(addition[keyPath: GesturePreferences.keyPath(for: mode)])
                    for other in supported where other != mode {
                        XCTAssertEqual(addition[keyPath: GesturePreferences.keyPath(for: other)],
                                       loop[keyPath: GesturePreferences.keyPath(for: other)])
                    }
                    if !adaptive { XCTAssertEqual(addition.adaptive, loop.adaptive) }
                }
                if !adaptive {
                    XCTAssertNil(GesturePreferences.updating(loop, mode: .adaptive, enabled: true, adaptive: false))
                }
            }
        }
    }
}
