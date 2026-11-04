import XCTest
import HeadphoneCore
import ExtensionProtocol
import ExtensionRuntime
import Maestro
import SwiftProtobuf
@testable import GoogleProvider

final class GoogleProcessTests: XCTestCase {
    func testRealGoogleChildUsesBrokerAndPreservesStateAndCommands() async throws {
        let broker = GoogleFixtureBroker()
        let executable = ProcessInfo.processInfo.environment["GOOGLE_PACKAGE_DIRECTORY"].map {
            URL(fileURLWithPath: $0).appendingPathComponent("Contents/MacOS/GoogleExtension")
        } ?? Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("GoogleExtension")
        let process = try await ExtensionProcess.launch(executable: executable, manifest: GoogleProfiles.manifest,
            compatibility: .init(version: .init(1,0,0), osVersion: .init(14,0,0), architecture: "arm64"), broker: broker)
        let context = SessionContext(instanceID: process.instanceID, sessionID: UUID(), deviceID: "fixture")
        await process.peer.setSession(context)
        await broker.attach(process.peer, context: context)
        do {
            let initial = try await process.peer.request(WireMethod.openSession,
                payload: OpenSession(context: context, device: .init(id: "fixture", name: "Personal buds"), modelID: GoogleProfiles.id + ".pro2"),
                timeout: 5, response: DeviceSnapshot.self)
            XCTAssertEqual(initial.components.first { $0.id == "left" }?.batteryPercent, 0)
            XCTAssertNil(initial.components.first { $0.id == "case" }?.batteryPercent)
            let command: CommandResult = try await process.peer.request(WireMethod.command,
                payload: DeviceOperation.set(featureID: CommonFeature.mono, value: .boolean(true)), context: context, timeout: 5, response: CommandResult.self)
            XCTAssertEqual(command.status, .confirmed)
            for _ in 0..<100 {
                if await broker.counts().speechReads == 1 { break }
                try await Task.sleep(for: .milliseconds(5))
            }
            let hydrationTimeout = Task {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                await process.stop()
            }
            for try await event in process.peer.events where event.method == WireMethod.snapshot {
                let state = try event.decode(DeviceSnapshot.self)
                if state.features.first(where: { $0.id == CommonFeature.gestures })?.availability == .ready { break }
            }
            hydrationTimeout.cancel()
            let singleSide: CommandResult = try await process.peer.request(WireMethod.command,
                payload: DeviceOperation.set(featureID: CommonFeature.gestures, value: .assignments(["left": "assistant", "right": "firmware:999"])),
                context: context, timeout: 5, response: CommandResult.self)
            XCTAssertEqual(singleSide.status, .confirmed)
            let blockedCycle: CommandResult = try await process.peer.request(WireMethod.command,
                payload: DeviceOperation.set(featureID: CommonFeature.noiseCycle, value: .choices(["cancellation", "off"])),
                context: context, response: CommandResult.self)
            XCTAssertEqual(blockedCycle.status, .rejected)
            let operations: [DeviceOperation] = [
                .set(featureID: CommonFeature.noiseControl, value: .choice("adaptive")),
                .set(featureID: CommonFeature.gestures, value: .assignments(["left": "assistant", "right": "noiseControl"])),
                .set(featureID: CommonFeature.noiseCycle, value: .choices(["cancellation", "transparency"])),
                .set(featureID: CommonFeature.equalizer, value: .equalizer(["lowBass": -6, "bass": -3, "mid": 0, "treble": 3, "upperTreble": 6])),
                .set(featureID: CommonFeature.equalizer, value: .choice("bassBoost")),
                .set(featureID: CommonFeature.balance, value: .number(-25)),
                .set(featureID: CommonFeature.balance, value: .number(25))
            ] + [CommonFeature.conversationDetection, CommonFeature.wearingDetection, CommonFeature.multipoint,
                 CommonFeature.touchControls, CommonFeature.volumeEQ, CommonFeature.hearingNotifications].map {
                    DeviceOperation.set(featureID: $0, value: .boolean(true))
                 }
            for operation in operations {
                let result: CommandResult = try await process.peer.request(WireMethod.command,
                    payload: operation, context: context, timeout: 5, response: CommandResult.self)
                XCTAssertEqual(result.status, .confirmed, "\(operation)")
            }
            let wireValues = await broker.writtenValues
            XCTAssertTrue(wireValues.contains { $0.currentAncrState == .adaptive })
            XCTAssertTrue(wireValues.contains { $0.gestureControl.left.type.value == .actionTargetAssistantQuery && $0.gestureControl.right.type.value == .actionTargetAncControl })
            XCTAssertTrue(wireValues.contains { $0.gestureControl.left.type.value == .actionTargetAssistantQuery && $0.gestureControl.right.type.value == .UNRECOGNIZED(999) })
            XCTAssertTrue(wireValues.contains { $0.ancrGestureLoop.active && $0.ancrGestureLoop.aware && !$0.ancrGestureLoop.off })
            XCTAssertTrue(wireValues.contains { $0.volumeAsymmetry == 50 })
            XCTAssertTrue(wireValues.contains { $0.volumeAsymmetry == 49 })
            XCTAssertTrue(wireValues.contains { $0.currentUserEq.lowBass == -6 && $0.currentUserEq.upperTreble == 6 })
            XCTAssertTrue(wireValues.contains { $0.currentUserEq.lowBass == 4 && $0.currentUserEq.bass == 3 })
            let rejected: CommandResult = try await process.peer.request(WireMethod.command,
                payload: DeviceOperation.set(featureID: GoogleProfiles.otts, value: .boolean(true)), context: context, response: CommandResult.self)
            XCTAssertEqual(rejected.status, .rejected)
            let timeout = Task {
                try? await Task.sleep(for: .seconds(5))
                await process.stop()
            }
            defer { timeout.cancel() }
            var receivedMono = false
            var receivedConversation = false
            var receivedFindBlocked = false
            for try await event in process.peer.events {
                guard event.method == WireMethod.snapshot else { continue }
                let value = try event.decode(DeviceSnapshot.self)
                if value.features.first(where: { $0.id == CommonFeature.mono })?.value == .boolean(true) { receivedMono = true }
                if value.features.first(where: { $0.id == CommonFeature.conversationDetection })?.value == .boolean(true) { receivedConversation = true }
                if case .blocked = value.features.first(where: { $0.id == CommonFeature.find })?.availability { receivedFindBlocked = true }
                if receivedMono && receivedConversation && receivedFindBlocked { break }
            }
            XCTAssertTrue(receivedMono, "Missing mono event")
            XCTAssertTrue(receivedConversation, "Missing settings event")
            XCTAssertTrue(receivedFindBlocked, "Missing optional loss event")
            let counters = await broker.counts()
            XCTAssertEqual(counters.runtime, 2, "One initial runtime and one primary subscription only")
            XCTAssertEqual(counters.oobe, 0)
            XCTAssertGreaterThan(counters.writes, 0)
            XCTAssertEqual(counters.speechReads, 1, "A slow initial read must yield to subscription state")
            await process.stop()
        } catch { await process.stop(); throw error }
    }
}

private actor GoogleFixtureBroker: HostTransportBroker {
    let channel = UUID()
    var peer: PipePeer?
    var context: SessionContext?
    let decoder = HDLCDecoder()
    var revision: UInt64 = 0
    var runtimeCount = 0
    var oobeCount = 0
    var writeCount = 0
    var speechReads = 0
    var writtenValues: [MaestroPw_SettingValue] = []
    var settings: Pw_Rpc_Packet_RpcPacket?
    func counts() -> (runtime: Int, oobe: Int, writes: Int, speechReads: Int) { (runtimeCount, oobeCount, writeCount, speechReads) }
    func attach(_ peer: PipePeer, context: SessionContext) { self.peer = peer; self.context = context }
    func open(_ request: TransportOpen, context: SessionContext) async throws -> TransportChannel {
        guard request.serviceID == GoogleProfiles.maestroService else { throw IPCError.remote("Optional GFPS absent") }
        return .init(id: channel)
    }
    func write(_ request: TransportBytes, context: SessionContext) async throws {
        var packets: [Pw_Rpc_Packet_RpcPacket] = []
        decoder.process(request.bytes, onFrame: { frame in
            if let packet = try? Pw_Rpc_Packet_RpcPacket(serializedBytes: frame.data) { packets.append(packet) }
        }, onError: { _ in })
        for packet in packets where packet.type == .request {
            var response = packet
            response.type = .response
            response.status = 0
            let method = packet.methodID
            if method == PigweedHash.hash("GetSoftwareInfo") {
                var software = MaestroPw_SoftwareInfo()
                software.firmware.left.versionString = "fixture"
                response.payload = try software.serializedData()
            } else if method == PigweedHash.hash("SubscribeRuntimeInfo") {
                runtimeCount += 1
                response.type = .serverStream
                var runtime = MaestroPw_RuntimeInfo()
                runtime.batteryInfo.left.level = 0; runtime.batteryInfo.left.state = .batteryCharging
                runtime.batteryInfo.right.level = 73; runtime.batteryInfo.right.state = .batteryCharging
                runtime.placement.leftBudInCase = false; runtime.placement.rightBudInCase = false
                response.payload = try runtime.serializedData()
            } else if method == PigweedHash.hash("SubscribeToSettingsChanges") {
                settings = packet
                continue
            } else if method == PigweedHash.hash("ReadSetting") {
                let read = try MaestroPw_ReadSettingMsg(serializedBytes: packet.payload)
                var result = MaestroPw_SettingsRsp()
                if read.settingsID == .allegroGestureEnable { result.value.gestureEnable = true }
                else if read.settingsID == .allegroGestureControl {
                    result.value.gestureControl.left.type.value = .actionTargetAncControl
                    result.value.gestureControl.right.type.value = .UNRECOGNIZED(999)
                }
                else if read.settingsID == .allegroSpeechDetection {
                    speechReads += 1
                    for _ in 0..<100 where settings == nil { try await Task.sleep(for: .milliseconds(5)) }
                    if var update = settings {
                        update.type = .serverStream
                        var reported = MaestroPw_SettingsRsp(); reported.value.speechDetection = true
                        update.payload = try reported.serializedData()
                        try await send(update, context: context)
                        try await Task.sleep(for: .milliseconds(20))
                    }
                    result.value.speechDetection = false
                }
                else { response.status = 2 }
                response.payload = try result.serializedData()
            } else if method == PigweedHash.hash("WriteSetting") {
                writeCount += 1
                writtenValues.append(try MaestroPw_WriteSettingMsg(serializedBytes: packet.payload).setting)
                response.payload = Data()
            } else if method == PigweedHash.hash("SubscribeToOobeActions") {
                oobeCount += 1; response.status = 12
            } else { response.status = 12 }
            try await send(response, context: context)
        }
    }
    private func send(_ packet: Pw_Rpc_Packet_RpcPacket, context: SessionContext) async throws {
        revision += 1
        let bytes = HDLCEncoder.encode(HDLCFrame(address: MaestroChannel.address(for: packet.channelID)!.value,
            control: HDLCConsts.unnumberedControl, data: try packet.serializedData()))
        try await peer?.sendEvent(WireMethod.transportBytes,
            payload: TransportBytes(channelID: channel, bytes: bytes), context: context, revision: revision)
    }
    func close(_ channel: TransportChannel, context: SessionContext) async {}
    func closeSession(_ context: SessionContext) async {}
}
