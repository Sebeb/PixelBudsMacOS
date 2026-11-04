import XCTest
import HeadphoneCore
@testable import PixelBudsBar

final class EqualizerPresentationTests: XCTestCase {
    func testBandsUseLogarithmicCentersOnlyWhenAllAreKnown() {
        let range = NumericRange(minimum: -10, maximum: 10, step: 1)
        let bands = [100.0, 1000, 10000].enumerated().map {
            EQBandDescriptor(id: "b\($0.offset)", name: "Band", frequencyHz: $0.element, gain: range)
        }
        XCTAssertEqual(EqualizerGeometry.xPositions(bands), [0, 0.5, 1])
        var unknown = bands
        unknown[1].frequencyHz = nil
        XCTAssertEqual(EqualizerGeometry.xPositions(unknown), [0, 0.5, 1])
        let uneven = [bands[0], EQBandDescriptor(id: "middle", name: "Middle", frequencyHz: 200, gain: range), bands[2]]
        XCTAssertEqual(EqualizerGeometry.xPositions(uneven)[1], log10(2) / 2, accuracy: 0.0001)
    }

    func testGainSnapsRelativeToProviderMinimumAndClamps() {
        let range = NumericRange(minimum: -3, maximum: 6, step: 2)
        XCTAssertEqual(EqualizerGeometry.snapped(0.2, range: range), 1)
        XCTAssertEqual(EqualizerGeometry.snapped(-100, range: range), -3)
        XCTAssertEqual(EqualizerGeometry.snapped(100, range: range), 6)
    }

    func testPresetReflectsCanonicalChoiceAndUnknownIsHonest() {
        let choices = [ChoiceDescriptor(id: "flat", name: "Flat")]
        XCTAssertEqual(EqualizerPresentation.preset(.choice("flat"), choices: choices), "flat")
        XCTAssertEqual(EqualizerPresentation.preset(.choice("newFirmware"), choices: choices), "")
        XCTAssertEqual(EqualizerPresentation.preset(.equalizer([:]), choices: choices), "")
        XCTAssertEqual(EqualizerPresentation.preset(nil, choices: choices), "")
    }

    func testGenericGroupingSortsPresetGraphThenNumericExtras() {
        let bass = FeatureDescriptor(id: "vendor.bass", name: "Clear Bass", verification: .experimental,
            access: .readWrite, editor: .number, range: .init(minimum: -10, maximum: 10, step: 1), section: .audio, groupID: CommonFeature.equalizer)
        let graph = FeatureDescriptor(id: "vendor.bands", name: "Custom equalizer", verification: .experimental,
            access: .readWrite, editor: .equalizer, section: .audio, groupID: CommonFeature.equalizer)
        let preset = FeatureDescriptor(id: CommonFeature.equalizer, name: "Equalizer", verification: .experimental,
            access: .readOnly, editor: .equalizer, choices: [.init(id: "flat", name: "Flat")], section: .audio, groupID: CommonFeature.equalizer)
        let other = FeatureDescriptor(id: "vendor.dsee", name: "DSEE", verification: .experimental,
            access: .readWrite, editor: .toggle, section: .audio)
        let groups = FeaturePresentation.groups([bass, graph, preset, other], audio: true)
        XCTAssertEqual(groups.map(\.title), ["Equalizer", "DSEE"])
        XCTAssertEqual(groups[0].features.map(\.id), [preset.id, graph.id, bass.id])
        XCTAssertTrue(FeaturePresentation.groups([bass, graph, preset, other], audio: false).isEmpty)
    }

    func testPresetOnlyProviderHasNoInventedBands() {
        let preset = FeatureDescriptor(id: CommonFeature.equalizer, name: "Equalizer", verification: .untested,
            access: .readWrite, editor: .equalizer, choices: [.init(id: "normal", name: "Normal")])
        let groups = FeaturePresentation.groups([preset], audio: true)
        XCTAssertEqual(groups.count, 1)
        XCTAssertTrue(groups[0].features[0].eqBands.isEmpty)
    }
    func testGesturePreviewsLocallyAndProducesOneCompletedValue() {
        let band = EQBandDescriptor(id: "mid", name: "Mid", gain: .init(minimum: -10, maximum: 10, step: 1))
        var gesture = EqualizerGesture()
        gesture.move(band: band, gains: ["mid": 0, "bass": 3], translation: -20, height: 100, span: 20)
        XCTAssertEqual(gesture.draft, ["mid": 4, "bass": 3])
        gesture.move(band: band, gains: ["mid": 0, "bass": 3], translation: -30, height: 100, span: 20)
        XCTAssertEqual(gesture.finish(bandID: "mid"), ["mid": 6, "bass": 3])
        XCTAssertNil(gesture.finish(bandID: "mid"))
        XCTAssertNil(gesture.draft)
    }

    func testCanonicalOrSessionInvalidationCancelsRemainderOfGesture() {
        let band = EQBandDescriptor(id: "mid", name: "Mid", gain: .init(minimum: -10, maximum: 10, step: 1))
        var gesture = EqualizerGesture()
        gesture.move(band: band, gains: ["mid": 0], translation: -20, height: 100, span: 20)
        gesture.cancel()
        gesture.move(band: band, gains: ["mid": 2], translation: -40, height: 100, span: 20)
        XCTAssertNil(gesture.draft)
        XCTAssertNil(gesture.finish(bandID: "mid"))
        gesture.move(band: band, gains: ["mid": 2], translation: -10, height: 100, span: 20)
        XCTAssertEqual(gesture.finish(bandID: "mid"), ["mid": 4])
    }

    func testClickAndReturningToOriginalGainDoNotWrite() {
        let band = EQBandDescriptor(id: "mid", name: "Mid", gain: .init(minimum: -10, maximum: 10, step: 1))
        var gesture = EqualizerGesture()
        gesture.move(band: band, gains: ["mid": 0], translation: 0, height: 100, span: 20)
        XCTAssertNil(gesture.finish(bandID: "mid"))
        gesture.move(band: band, gains: ["mid": 0], translation: -20, height: 100, span: 20)
        gesture.move(band: band, gains: ["mid": 0], translation: 0, height: 100, span: 20)
        XCTAssertNil(gesture.finish(bandID: "mid"))
    }

}
