import Foundation
import CMDR

public enum MDRFamily: String, Codable, Sendable {
    case v1 = "V1", v2 = "V2"
    public var serviceUUID: String { self == .v1 ? SonyService.v1 : SonyService.v2 }
    var protocolVersion: MDRProtocolVersion { MDRProtocolVersion(self == .v1 ? SonyProtocolV1 : SonyProtocolV2) }
}

public enum SonyService {
    public static let v1 = "96cc203e-5068-46ad-b32d-e316f5e069ba"
    public static let v2 = "956c7b26-d49a-4ba8-b03f-b17d393cb6e2"
}

public struct MDRError: Error, Equatable, CustomStringConvertible {
    public var code: UInt32
    public var detail: String
    public var description: String { "libmdr error \(code): \(detail)" }
}

/// One libmdr instance bound to a brokered connection. Not thread safe: the owning
/// session actor is its only caller, which also satisfies libmdr's single-thread rule.
final class MDRDevice {
    private let connection: OpaquePointer
    private var handle: OpaquePointer?
    let family: MDRFamily

    init(family: MDRFamily) throws {
        self.family = family
        guard let connection = sonyBrokeredConnectionCreate() else { throw MDRError(code: 2, detail: "out of memory") }
        self.connection = connection
        var created: OpaquePointer?
        let result = mdrHeadphonesCreate(sonyMDRHeaderABIVersion(), sonyBrokeredConnectionVTable(connection),
                                         family.protocolVersion, &created)
        guard result == SonyResultOK, let created else {
            sonyBrokeredConnectionDestroy(connection)
            throw MDRError(code: result, detail: String(cString: mdrResultString(result)))
        }
        handle = created
    }

    deinit {
        if let handle { mdrHeadphonesDestroy(handle) }
        sonyBrokeredConnectionDestroy(connection)
    }

    private var h: OpaquePointer { handle! }

    func requestInit() throws { try check(mdrHeadphonesRequestInit(h, MDRHeadphonesInitFlags(SonyInitDefault))) }

    func push(_ bytes: Data) -> Bool {
        bytes.withUnsafeBytes { sonyBrokeredConnectionPush(connection, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) == 1 }
    }

    func drainOutbound() -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = sonyBrokeredConnectionDrain(connection, &buffer, buffer.count)
            if count == 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    func markClosed() { sonyBrokeredConnectionMarkClosed(connection) }

    /// One libmdr step. A non-OK result is fatal for this instance.
    func poll() -> Result<MDREvent, MDRError> {
        var event = MDREvent(SonyEventNone)
        let result = mdrHeadphonesPoll(h, &event)
        return result == SonyResultOK ? .success(event) : .failure(MDRError(code: result, detail: lastError))
    }

    var isInitialized: Bool { mdrHeadphonesIsInitialized(h) == SonyTrue }
    var isReady: Bool { mdrHeadphonesIsReady(h) == SonyTrue }
    var isDirty: Bool { mdrHeadphonesIsDirty(h) == SonyTrue }

    func commit() -> MDRResult { mdrHeadphonesRequestCommit(h) }

    func requestSync(_ flags: MDRHeadphonesSyncFlags) -> MDRResult { mdrHeadphonesRequestSync(h, flags) }

    func pendingSync() -> MDRHeadphonesSyncFlags {
        var flags = MDRHeadphonesSyncFlags(0)
        _ = mdrHeadphonesGetSync(h, &flags)
        return flags
    }

    func available(_ feature: UInt32) -> Bool {
        var availability = MDRFeatureAvailability(0)
        return mdrHeadphonesGetFeature(h, MDRFeature(feature), &availability) == SonyResultOK && availability == SonyAvailable
    }

    func text(_ kind: UInt32, index: UInt32 = 0) -> String? {
        var size: UInt32 = 0
        guard mdrHeadphonesGetText(h, MDRText(kind), index, nil, &size) == SonyResultOK, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard mdrHeadphonesGetText(h, MDRText(kind), index, &buffer, &size) == SonyResultOK else { return nil }
        let value = String(cString: buffer)
        return value.isEmpty ? nil : value
    }

    var lastError: String { text(SonyTextLastError) ?? "unknown" }

    var model: MDRModel {
        var model = MDRModel()
        _ = mdrHeadphonesGetModel(h, &model)
        return model
    }

    func batteries() -> [MDRBattery] {
        var list = [MDRBattery](repeating: MDRBattery(), count: 4)
        var count = UInt32(list.count)
        guard mdrHeadphonesGetBatteries(h, &list, &count) == SonyResultOK else { return [] }
        return Array(list.prefix(Int(count)))
    }

    func wearingStatus() -> MDRWearingStatus? {
        var status = MDRWearingStatus(0)
        return mdrHeadphonesGetWearingStatus(h, &status) == SonyResultOK ? status : nil
    }

    func noiseControl(_ view: UInt32) -> MDRNoiseControl? {
        var value = MDRNoiseControl()
        return mdrHeadphonesGetNoiseControl(h, MDRPropertyType(view), &value) == SonyResultOK ? value : nil
    }
    func setNoiseControl(_ value: MDRNoiseControl) throws {
        var value = value
        try check(mdrHeadphonesSetNoiseControl(h, &value))
    }

    func speakToChat(_ view: UInt32) -> MDRSpeakToChat? {
        var value = MDRSpeakToChat()
        return mdrHeadphonesGetSpeakToChat(h, MDRPropertyType(view), &value) == SonyResultOK ? value : nil
    }
    func setSpeakToChat(_ value: MDRSpeakToChat) throws {
        var value = value
        try check(mdrHeadphonesSetSpeakToChat(h, &value))
    }

    func equalizer(_ view: UInt32) -> MDREqualizer? {
        var value = MDREqualizer()
        return mdrHeadphonesGetEqualizer(h, MDRPropertyType(view), &value) == SonyResultOK ? value : nil
    }
    func equalizerPresets() -> [MDREqualizerPreset] {
        var list = [MDREqualizerPreset](repeating: 0, count: 64)
        var count = UInt32(list.count)
        guard mdrHeadphonesGetEqualizerPresets(h, &list, &count) == SonyResultOK else { return [] }
        return Array(list.prefix(Int(count)))
    }
    func equalizerBands(_ view: UInt32) -> [Int32] {
        var list = [Int32](repeating: 0, count: 16)
        var count = UInt32(list.count)
        guard mdrHeadphonesGetEqualizerBands(h, MDRPropertyType(view), &list, &count) == SonyResultOK else { return [] }
        return Array(list.prefix(Int(count)))
    }
    func setEqualizerPreset(_ preset: MDREqualizerPreset) throws { try check(mdrHeadphonesSetEqualizerPreset(h, preset)) }
    func setEqualizerBands(_ bands: [Int32]) throws { try check(mdrHeadphonesSetEqualizerBands(h, bands, UInt32(bands.count))) }
    func setClearBass(_ value: Int32) throws { try check(mdrHeadphonesSetEqualizerClearBass(h, value)) }
    func setDSEE(_ enabled: Bool) throws { try check(mdrHeadphonesSetDSEE(h, MDRBoolean(enabled ? SonyTrue : SonyFalse))) }

    func power(_ view: UInt32) -> MDRPower? {
        var value = MDRPower()
        return mdrHeadphonesGetPower(h, MDRPropertyType(view), &value) == SonyResultOK ? value : nil
    }
    func setPower(_ value: MDRPower) throws {
        var value = value
        try check(mdrHeadphonesSetPower(h, &value))
    }

    func voiceGuidance(_ view: UInt32) -> MDRVoiceGuidance? {
        var value = MDRVoiceGuidance()
        return mdrHeadphonesGetVoiceGuidance(h, MDRPropertyType(view), &value) == SonyResultOK ? value : nil
    }
    func setVoiceGuidance(_ value: MDRVoiceGuidance) throws {
        var value = value
        try check(mdrHeadphonesSetVoiceGuidance(h, &value))
    }

    private func check(_ result: MDRResult) throws {
        guard result == SonyResultOK else { throw MDRError(code: result, detail: String(cString: mdrResultString(result))) }
    }
}
