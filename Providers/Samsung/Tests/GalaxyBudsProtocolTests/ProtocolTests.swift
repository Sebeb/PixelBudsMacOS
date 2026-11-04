import XCTest
@testable import GalaxyBudsProtocol

/// Every vector here is synthetic: built by hand from the documented layout, never captured
/// from a device. Passing them proves internal consistency, not hardware compatibility.
final class FramingTests: XCTestCase {
    func testCRCMatchesTheStandardXmodemCheckValue() {
        XCTAssertEqual(CRC16.xmodem(Array("123456789".utf8)), 0x31C3)
        XCTAssertEqual(CRC16.xmodem([]), 0)
    }

    func testStandardFrameLayout() {
        let frame = FrameCodec.encode(Message(id: MessageID.noiseControls, payload: [0x01]), framing: .standard)
        let crc = CRC16.xmodem([0x78, 0x01])
        XCTAssertEqual(frame, [0xFD, 0x04, 0x00, 0x78, 0x01, UInt8(crc & 0xFF), UInt8(crc >> 8), 0xDD])
    }

    func testLegacyFrameLayout() {
        let frame = FrameCodec.encode(Message(id: 0x61, payload: [0x02, 0x03], typeFlag: true), framing: .legacy)
        let crc = CRC16.xmodem([0x61, 0x02, 0x03])
        XCTAssertEqual(frame, [0xFE, 0x01, 0x05, 0x61, 0x02, 0x03, UInt8(crc & 0xFF), UInt8(crc >> 8), 0xEE])
    }

    func testHeaderFlagsRoundTrip() {
        let message = Message(id: 0x10, payload: Array(repeating: 7, count: 300), typeFlag: true, isFragment: true)
        let frame = FrameCodec.encode(message, framing: .standard)
        XCTAssertEqual(UInt16(frame[1]) | UInt16(frame[2]) << 8, 0x3000 | 303)
        var decoder = StreamDecoder(framing: .standard)
        XCTAssertEqual(decoder.append(frame), [.message(message)])
    }

    func testByteAtATimeAndCoalescedDelivery() {
        let a = FrameCodec.encode(Message(id: 97, payload: Array(0..<40)), framing: .standard)
        let b = FrameCodec.encode(Message(id: 66, payload: [120, 2]), framing: .standard)
        var decoder = StreamDecoder(framing: .standard)
        var outputs: [StreamDecoder.Output] = []
        for byte in a { outputs += decoder.append([byte]) }
        XCTAssertEqual(outputs.count, 1)
        outputs = decoder.append(b + a)
        XCTAssertEqual(outputs.count, 2)
        XCTAssertEqual(decoder.bufferedCount, 0)
    }

    func testCorruptionIsReportedAndTheStreamResynchronizes() {
        var bad = FrameCodec.encode(Message(id: 97, payload: [1, 2, 3]), framing: .standard)
        bad[4] ^= 0xFF
        var badEnd = FrameCodec.encode(Message(id: 96, payload: [9]), framing: .standard)
        badEnd[badEnd.count - 1] = 0x00
        let good = FrameCodec.encode(Message(id: 66, payload: [144]), framing: .standard)
        var decoder = StreamDecoder(framing: .standard)
        let outputs = decoder.append([0x00, 0x13] + bad + badEnd + good)
        XCTAssertEqual(outputs.first, .error(.badStart(0x00)))
        XCTAssertTrue(outputs.contains { if case .error(.badChecksum) = $0 { true } else { false } })
        XCTAssertTrue(outputs.contains(.error(.badEnd(0x00))))
        XCTAssertEqual(outputs.last, .message(Message(id: 66, payload: [144])))
    }

    func testUndersizedHeaderAndRunawayBufferAreBounded() {
        var decoder = StreamDecoder(framing: .standard)
        XCTAssertEqual(decoder.append([0xFD, 0x02, 0x00]), [.error(.sizeOutOfRange(2))])
        // A header claiming the maximum size waits for bytes but never exceeds the buffer cap.
        let outputs = decoder.append([0xFD, 0xFF, 0x03] + Array(repeating: 0x11, count: StreamDecoder.maximumBuffered))
        XCTAssertTrue(outputs.isEmpty || outputs.allSatisfy { if case .error = $0 { true } else { false } })
        XCTAssertLessThanOrEqual(decoder.bufferedCount, StreamDecoder.maximumBuffered)
    }
}

final class StatusTests: XCTestCase {
    /// Builds an extended status payload for Buds Live or newer from named fields.
    func extended(revision: UInt8, left: UInt8 = 80, right: UInt8 = 70, placement: UInt8 = 0x13, caseBattery: UInt8 = 55,
                  eq: UInt8 = 0, touch: UInt8 = 0, noise: UInt8 = 0, deviceID: UInt16, ambient: UInt8? = nil) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 26)
        p[0] = revision; p[2] = left; p[3] = right; p[6] = placement; p[7] = caseBattery
        p[9] = eq; p[10] = touch; p[12] = noise
        p[14] = UInt8(deviceID & 0xFF); p[15] = UInt8(deviceID >> 8); p[16] = p[14]; p[17] = p[15]
        if let ambient { p[23] = ambient }
        return p
    }

    func testIdentificationAndScope() {
        XCTAssertEqual(GalaxyModel(deviceID: 340), .buds3Pro)
        XCTAssertEqual(GalaxyModel(deviceID: 14337), .buds2)
        XCTAssertEqual(GalaxyModel(deviceID: 330), .budsFE)
        XCTAssertFalse(GalaxyModel.budsFE.isInScope)
        XCTAssertFalse(GalaxyModel.buds3FE.isInScope)
        XCTAssertFalse(GalaxyModel.budsCore.isInScope)
        XCTAssertNil(GalaxyModel(deviceID: 999))
        let ids = try? StatusDecoder.deviceIDs(extendedStatus: extended(revision: 1, deviceID: 359))
        XCTAssertEqual(ids?.right, 359)
    }

    func testBuds2TouchLockLayoutDependsOnRevision() throws {
        // Revision 3: one locked byte.
        let old = try StatusDecoder.extendedStatus(extended(revision: 3, touch: 1, deviceID: 313), model: .buds2)
        XCTAssertEqual(old.touchLock, .simple(locked: true))
        XCTAssertEqual(old.touchLock?.touchEnabled, false)
        // Revision 4: bit 7 set means unlocked; lower bits are per-gesture switches.
        let new = try StatusDecoder.extendedStatus(extended(revision: 4, touch: 0x8F, deviceID: 313), model: .buds2)
        XCTAssertEqual(new.touchLock, .advanced(raw: 0x8F))
        XCTAssertEqual(new.touchLock?.touchEnabled, true)
        XCTAssertFalse(Capabilities(model: .buds2, revision: 3).advancedTouchLock)
        XCTAssertTrue(Capabilities(model: .buds2, revision: 4).advancedTouchLock)
    }

    func testNoiseFieldsDifferByModel() throws {
        let live = try StatusDecoder.extendedStatus(extended(revision: 2, noise: 1, deviceID: 278), model: .budsLive)
        XCTAssertEqual(live.ancEnabled, true)
        XCTAssertNil(live.noiseMode)
        XCTAssertNil(live.ambientLevel)
        let pro = try StatusDecoder.extendedStatus(extended(revision: 2, noise: 2, deviceID: 298, ambient: 3), model: .budsPro)
        XCTAssertEqual(pro.noiseMode, .ambient)
        XCTAssertEqual(pro.ambientLevel, 3)
        // Buds2 Pro has no plain ambient volume field.
        let twoPro = try StatusDecoder.extendedStatus(extended(revision: 2, noise: 1, deviceID: 325, ambient: 2), model: .buds2Pro)
        XCTAssertEqual(twoPro.noiseMode, .noiseReduction)
        XCTAssertNil(twoPro.ambientLevel)
    }

    func testBudsPlusUsesItsOwnOffsets() throws {
        var p = [UInt8](repeating: 0, count: 24)
        p[0] = 9; p[2] = 10; p[3] = 20; p[6] = 0x21; p[7] = 30; p[8] = 1; p[9] = 2; p[11] = 3; p[12] = 1
        p[15] = 0x02; p[16] = 0x01 // 258 little-endian
        let status = try StatusDecoder.extendedStatus(p, model: .budsPlus)
        XCTAssertEqual(status.ambientEnabled, true)
        XCTAssertEqual(status.ambientLevel, 2)
        XCTAssertEqual(status.equalizerMode, 3)
        XCTAssertEqual(status.touchLock, .simple(locked: true))
        XCTAssertEqual(status.deviceIDLeft, 258)
        XCTAssertEqual(status.left.placement, .idle)
        XCTAssertEqual(status.right.placement, .wearing)
    }

    func testLegacyBudsLayout() throws {
        var p = [UInt8](repeating: 0, count: 14)
        p[2] = 40; p[3] = 50; p[6] = 0x10; p[7] = 1
        let status = try StatusDecoder.extendedStatus(p, model: .buds)
        XCTAssertEqual(status.left, BudState(battery: 40, placement: .wearing))
        XCTAssertEqual(status.right, BudState(battery: 50, placement: nil))
        XCTAssertNil(status.caseBattery)
        XCTAssertFalse(Capabilities(model: .buds, revision: 9).writable)
    }

    func testChargingBitsOnlyWhereSupported() throws {
        let payload: [UInt8] = [10, 90, 91, 1, 0, 0x33, 44, 0x14]
        XCTAssertNil(try StatusDecoder.status(payload, model: .buds2, revision: 9).left.charging)
        let charging = try StatusDecoder.status(payload, model: .buds2, revision: 10)
        XCTAssertEqual(charging.left.charging, true)
        XCTAssertEqual(charging.right.charging, true)
        XCTAssertEqual(charging.caseBattery, 44)
        XCTAssertEqual(try StatusDecoder.status([10, 90, 91, 1, 0, 0x33, 44, 0x00], model: .buds3, revision: 1).left.charging, false)
    }

    func testTruncatedPayloadThrowsInsteadOfGuessing() {
        XCTAssertThrowsError(try StatusDecoder.extendedStatus([1, 0, 80], model: .buds3)) { error in
            XCTAssertEqual(error as? DecodeError, .truncated(messageID: 97, needed: 7, actual: 3))
        }
    }
}

final class CommandTests: XCTestCase {
    func testPayloads() {
        XCTAssertEqual(Command.noiseMode(.ambient).payload(for: nil), [2])
        XCTAssertEqual(Command.equalizer(nil).payload(for: nil), [0])
        XCTAssertEqual(Command.equalizer(.clear).payload(for: nil), [4])
        XCTAssertEqual(Command.ambientLevel(9).messageID, MessageID.ambientVolume)
        XCTAssertEqual(Command.touchControls(enabled: false, current: .simple(locked: false)).payload(for: nil), [1])
        XCTAssertEqual(Command.findStart.payload(for: nil), [])
        XCTAssertEqual(Command.findStop.messageID, 161)
    }

    func testAdvancedTouchLockPreservesGestureBits() {
        // single, double and hold on; triple off; call bits: double-tap call on.
        let raw: UInt8 = 0x80 | 0x08 | 0x04 | 0x01 | 0x10
        let full = Capabilities(model: .buds3, revision: 1)
        XCTAssertEqual(Command.touchControls(enabled: false, current: .advanced(raw: raw)).payload(for: full), [0, 1, 1, 0, 1, 1, 0])
        let early = Capabilities(model: .buds2, revision: 5)
        XCTAssertEqual(Command.touchControls(enabled: true, current: .advanced(raw: raw)).payload(for: early), [1, 1, 1, 0, 1])
    }

    func testAcknowledgementEcho() {
        let ack = Acknowledgement(Message(id: 66, payload: [120, 1]))
        XCTAssertEqual(ack?.messageID, 120)
        XCTAssertEqual(Command.noiseMode(.noiseReduction).echoedValue, 1)
        XCTAssertNil(Command.ambient(true).echoedValue)
        XCTAssertNil(Acknowledgement(Message(id: 66)))
    }
}
