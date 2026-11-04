import XCTest
import HeadphoneCore
import ExtensionProtocol
import ExtensionRuntime
import CMDR
@testable import SonyProvider

final class BridgeTests: XCTestCase {
    func testBrokeredConnectionIsNonBlockingAndHonoursClose() {
        let connection = sonyBrokeredConnectionCreate()!
        defer { sonyBrokeredConnectionDestroy(connection) }
        let vtable = sonyBrokeredConnectionVTable(connection)!.pointee
        var buffer = [CChar](repeating: 0, count: 8)
        var received: Int32 = -1
        XCTAssertEqual(vtable.recv(vtable.user, &buffer, 8, &received), SonyResultInProgress)
        XCTAssertEqual(received, 0)
        XCTAssertEqual(sonyBrokeredConnectionPush(connection, [1, 2, 3], 3), 1)
        XCTAssertEqual(vtable.recv(vtable.user, &buffer, 2, &received), SonyResultOK)
        XCTAssertEqual(received, 2)
        var sent: Int32 = 0
        XCTAssertEqual(vtable.send(vtable.user, [9, 8], 2, &sent), SonyResultOK)
        var out = [UInt8](repeating: 0, count: 4)
        XCTAssertEqual(sonyBrokeredConnectionDrain(connection, &out, 4), 2)
        XCTAssertEqual(Array(out.prefix(2)), [9, 8])
        XCTAssertNotNil(vtable.getLastError(vtable.user))
        sonyBrokeredConnectionMarkClosed(connection)
        XCTAssertEqual(vtable.recv(vtable.user, &buffer, 8, &received), SonyResultOK) // drains what remains
        XCTAssertEqual(vtable.recv(vtable.user, &buffer, 8, &received), UInt32(MDR_RESULT_ERROR_NO_CONNECTION))
        XCTAssertEqual(sonyMDRHeaderABIVersion(), 9)
    }

    func testFramingHelperMatchesUpstreamCapture() throws {
        // The first V1 data packet of the WH-1000XM3 capture round-trips through our test framer.
        let packets = try Capture.rx("WH-1000XM3-4.5.2")
        let data = packets.compactMap { MDRFrame.unpack($0).first }.first { $0.type == MDRFrame.data }!
        let packet = packets.first { MDRFrame.unpack($0).first?.payload == data.payload }!
        XCTAssertEqual(MDRFrame.pack(type: data.type, seq: data.seq, payload: data.payload), packet)
    }

    /// Replays an upstream capture straight into libmdr through the brokered vtable.
    func replay(_ name: String, family: MDRFamily) throws -> (MDRDevice, Discovery) {
        let device = try MDRDevice(family: family)
        try device.requestInit()
        XCTAssertTrue(device.push(Data(try Capture.rx(name).flatMap { $0 })))
        var initialized = false
        for _ in 0..<4000 where !initialized {
            if case .success(let event) = device.poll(), event == SonyEventInitializeComplete { initialized = true }
            _ = device.drainOutbound()
        }
        XCTAssertTrue(initialized, "\(name) did not finish initialization: \(device.lastError)")
        return (device, Discovery(device))
    }

    func testV1CaptureDiscovery() throws {
        let (device, discovery) = try replay("WH-1000XM3-4.5.2", family: .v1)
        XCTAssertEqual(device.text(SonyTextModelName), "WH-1000XM3")
        XCTAssertEqual(Catalog.model(reportedName: "WH-1000XM3")?.profileID, "sony.wh-1000xm3")
        XCTAssertEqual(discovery.components?.map(\.role), [.headset])
        let ids = discovery.features.map(\.id)
        XCTAssertTrue(ids.contains(CommonFeature.noiseControl))
        XCTAssertTrue(ids.contains(Catalog.dseeFeature))
        XCTAssertTrue(ids.contains(Catalog.voiceGuidanceFeature))
        XCTAssertFalse(ids.contains(CommonFeature.conversationDetection), "WH-1000XM3 does not advertise Speak-to-Chat")
        XCTAssertFalse(ids.contains(Catalog.adaptiveAmbientFeature))
        XCTAssertEqual(discovery.noiseModes.map(\.id), ["off", "noiseCancelling", "windNoiseReduction", "ambient"])
        XCTAssertEqual(Values.feature(CommonFeature.noiseControl, device: device, view: SonyPropertyCurrent), .choice("noiseCancelling"))
        XCTAssertTrue(discovery.features.allSatisfy { $0.verification == .experimental })
    }

    func testNoiseDescriptorsUseCommonCategoriesAndDistinctCommandIDs() throws {
        var discovery = Discovery(family: .v1)
        discovery.noiseCancelling = true
        discovery.ambient = true
        let feature = try XCTUnwrap(discovery.features.first { $0.id == CommonFeature.noiseControl })
        XCTAssertEqual(feature.noiseModes.map(\.id), ["off", "noiseCancelling", "windNoiseReduction", "ambient"])
        XCTAssertEqual(feature.noiseModes.map(\.name), ["Off", "Noise cancelling", "Wind noise reduction", "Ambient sound"])
        XCTAssertEqual(feature.noiseModes.map(\.category), ["off", "cancellation", "cancellation", "transparency"])
        XCTAssertEqual(feature.choices.map(\.id), feature.noiseModes.map(\.id))
        XCTAssertEqual(feature.choices.map(\.name), feature.noiseModes.map(\.name))
        discovery.family = .v2
        XCTAssertEqual(discovery.noiseModes.map(\.id), ["off", "noiseCancelling", "ambient"])
        XCTAssertEqual(discovery.noiseModes.map(\.category), ["off", "cancellation", "transparency"])
    }

    func testModelArtworkDoesNotOverrideDiscoveredTopology() throws {
        let model = try XCTUnwrap(Catalog.profileModel(id: "sony.wh-1000xm4"))
        var discovery = Discovery(family: .v1)
        XCTAssertNil(discovery.components(model: model))
        discovery.batteryLeftRight = true
        discovery.batteryCase = false
        XCTAssertEqual(discovery.components(model: model)?.map(\.role), [.left, .right])
        discovery.batteryCase = true
        XCTAssertEqual(discovery.components(model: model)?.map(\.role), [.left, .right, .caseUnit])
        discovery.batteryLeftRight = false
        discovery.batterySingle = true
        XCTAssertEqual(discovery.components(model: model)?.map(\.role), [.headset])
        XCTAssertEqual(discovery.components(model: model)?.first?.menuBarArtwork,
                       Catalog.profile(model).components.first?.menuBarArtwork)
    }

    func testReportedV1NoiseModeRetainsEachCommandIdentity() {
        var noise = MDRNoiseControl()
        noise.mode = MDRNoiseMode(SonyNoiseOff)
        XCTAssertEqual(Values.noiseChoice(noise, family: .v1), "off")
        noise.mode = MDRNoiseMode(SonyNoiseV1On)
        for (level, choice) in [(UInt32(SonyNoiseV1CancellingLevel), "noiseCancelling"),
                                (0, "windNoiseReduction"), (1, "ambient"), (20, "ambient")] {
            noise.ambient_level = level
            XCTAssertEqual(Values.noiseChoice(noise, family: .v1), choice)
        }
    }

    func testV2CaptureDiscovery() throws {
        let (device, discovery) = try replay("WF-LC900-2.0.3", family: .v2)
        let name = try XCTUnwrap(device.text(SonyTextModelName))
        XCTAssertEqual(name, "LinkBuds Clip")
        XCTAssertEqual(Catalog.model(reportedName: name)?.code, "WF-LC900")
        XCTAssertEqual(discovery.components?.map(\.role), [.left, .right, .caseUnit])
        XCTAssertTrue(discovery.noiseModes.isEmpty, "WF-LC900 advertises neither NC nor ambient sound")
        // No preset list is advertised, so presets are shown read-only and never guessed.
        XCTAssertEqual(discovery.features.first { $0.id == CommonFeature.equalizer }?.access, .readOnly)
        XCTAssertEqual(discovery.features.first { $0.id == Catalog.customEqualizerFeature }?.eqBands.count, 10)
        XCTAssertFalse(discovery.features.contains { $0.id == Catalog.clearBassFeature })
        XCTAssertFalse(discovery.features.contains { $0.id == CommonFeature.wearingDetection }, "auto pause is not advertised")
        XCTAssertFalse(device.batteries().isEmpty)
    }

    func testCatalogHonestyAndResources() throws {
        let manifest = Catalog.manifest
        XCTAssertEqual(manifest.models.count, Catalog.models.count + 2)
        XCTAssertTrue(manifest.models.allSatisfy { $0.verification == .untested && $0.features.isEmpty })
        XCTAssertTrue(Catalog.models.allSatisfy { $0.code.hasPrefix("WH-") || $0.code.hasPrefix("WF-") })
        XCTAssertEqual(Set(manifest.matchingRules.flatMap(\.serviceIDs)), [SonyService.v1, SonyService.v2])
        XCTAssertNil(Catalog.model(reportedName: "Pixel Buds Pro"))
        XCTAssertNil(Catalog.model(reportedName: "WH-1000XM"))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Resources/extension-manifest.json")), try encoder.encode(manifest),
                       "Run Scripts/build-manufacturer-extensions.sh --sony --resources-only")
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Resources/support-matrix.json")), try encoder.encode(SupportMatrix.current))
        for reference in manifest.models.flatMap({ [$0.menuBarArtwork, $0.popupArtwork] + $0.components.flatMap { [$0.menuBarArtwork, $0.popupArtwork] } }).compactMap({ $0 }) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Resources/" + reference.path).path))
        }
        for notice in ["SonyHeadphonesClient-LICENSE.txt", "fmt-LICENSE.txt"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Resources/Licenses/" + notice).path))
        }
    }
}

final class HelperTests: XCTestCase {
    let compatibility = HostCompatibility(version: .init(1, 0, 0), osVersion: .init(14, 0, 0), architecture: "arm64")
    var helper: URL {
        if let path = ProcessInfo.processInfo.environment["SONY_HEADPHONES_HELPER"] { return URL(fileURLWithPath: path) }
        return Bundle(for: HelperTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("SonyHeadphonesExtension")
    }

    func launch(_ fake: FakeSony) async throws -> ExtensionProcess {
        let process = try await ExtensionProcess.launch(executable: helper, manifest: Catalog.manifest, compatibility: compatibility, broker: fake)
        fake.peer = process.peer
        return process
    }

    func open(_ process: ExtensionProcess, model: String, services: [String]) async throws -> (SessionContext, DeviceSnapshot) {
        let context = SessionContext(instanceID: process.instanceID, sessionID: UUID(), deviceID: "sony-1")
        await process.peer.setSession(context)
        let snapshot = try await process.peer.request(WireMethod.openSession,
            payload: OpenSession(context: context, device: .init(id: "sony-1", name: "My headphones", serviceIDs: services), modelID: model),
            timeout: 15, response: DeviceSnapshot.self)
        return (context, snapshot)
    }

    func command(_ process: ExtensionProcess, _ operation: DeviceOperation, _ context: SessionContext) async throws -> CommandResult {
        try await process.peer.request(WireMethod.command, payload: operation, context: context, timeout: 15, response: CommandResult.self)
    }

    func testHelperHandshakesAndStopsOnEOF() async throws {
        let process = try await launch(FakeSony())
        XCTAssertTrue(process.isRunning)
        await process.stop()
        for _ in 0..<40 where process.isRunning { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertFalse(process.isRunning)
    }

    func testV1SessionFromCaptureWritesWithACKSemantics() async throws {
        let fake = FakeSony()
        fake.replay = try Capture.rx("WH-1000XM3-4.5.2")
        let process = try await launch(fake)
        defer { Task { await process.stop() } }
        let (context, snapshot) = try await open(process, model: Catalog.v1FamilyID, services: [SonyService.v1.uppercased()])
        XCTAssertEqual(fake.opened, [SonyService.v1])
        XCTAssertEqual(snapshot.profile.id, "sony.wh-1000xm3")
        XCTAssertEqual(snapshot.profile.verification, .untested)
        XCTAssertEqual(snapshot.components.map(\.id), ["headset"])
        let catalogProfile = Catalog.profile(try XCTUnwrap(Catalog.profileModel(id: snapshot.profile.id)))
        XCTAssertEqual(snapshot.profile.components.first?.menuBarArtwork, catalogProfile.components.first?.menuBarArtwork)
        XCTAssertEqual(snapshot.profile.components.first?.popupArtwork, catalogProfile.components.first?.popupArtwork)
        XCTAssertEqual(snapshot.components.first?.batteryPercent, 100)
        XCTAssertEqual(snapshot.components.first?.firmware, "4.5.2")
        XCTAssertNotNil(snapshot.features.first { $0.id == CommonFeature.noiseControl }?.value)
        // Let the capture's trailing NC/ASM notifications drain before driving transitions.
        try await Task.sleep(nanoseconds: 300_000_000)

        // ACK plus a device notification: confirmed. Payloads are the capture's own
        // NCASM_NTFY_PARAM frames, effect byte cleared (off) or set (on with NC level).
        func notify(_ effect: UInt8) -> (UInt8, UInt8, [UInt8]) -> [[UInt8]] {
            { _, seq, _ in
                [MDRFrame.pack(type: MDRFrame.ack, seq: 1 - seq, payload: []),
                 MDRFrame.pack(type: MDRFrame.data, seq: fake.nextDeviceSeq(), payload: [0x69, 0x02, effect, 0x02, 0x02, 0x01, 0x00, 0x00])]
            }
        }
        fake.respond = notify(0)
        let first = try await command(process, .set(featureID: CommonFeature.noiseControl, value: .choice("off")), context)
        XCTAssertEqual(first.status, .confirmed, first.message ?? "")
        fake.respond = notify(1)
        let nc = try await command(process, .set(featureID: CommonFeature.noiseControl, value: .choice("noiseCancelling")), context)
        XCTAssertEqual(nc.status, .confirmed, nc.message ?? "")

        // ACK without any report: delivery only, never claimed as applied.
        fake.respond = { _, seq, _ in [MDRFrame.pack(type: MDRFrame.ack, seq: 1 - seq, payload: [])] }
        let off = try await command(process, .set(featureID: CommonFeature.noiseControl, value: .choice("off")), context)
        XCTAssertEqual(off.status, .accepted, off.message ?? "")
        let level = try await command(process, .set(featureID: Catalog.ambientLevelFeature, value: .number(5)), context)
        XCTAssertEqual(level.status, .rejected, "ambient level needs ambient mode")

        let find = try await command(process, .find(componentIDs: ["headset"], active: true), context)
        XCTAssertEqual(find.status, .rejected)
        let unadvertised = try await command(process, .set(featureID: CommonFeature.conversationDetection, value: .boolean(true)), context)
        XCTAssertEqual(unadvertised.status, .rejected)
    }

    func testV2PreferredAndModelRefinedFromHandshake() async throws {
        let fake = FakeSony()
        fake.replay = try Capture.rx("WF-LC900-2.0.3")
        let process = try await launch(fake)
        defer { Task { await process.stop() } }
        let (context, snapshot) = try await open(process, model: Catalog.v2FamilyID, services: [SonyService.v1, SonyService.v2])
        XCTAssertEqual(fake.opened, [SonyService.v2])
        XCTAssertEqual(snapshot.profile.id, "sony.wf-lc900")
        XCTAssertEqual(snapshot.components.map(\.id), ["left", "right", "case"])
        XCTAssertFalse(snapshot.profile.features.contains { $0.id == CommonFeature.noiseControl })

        // No acknowledgement at all: timed out, not accepted.
        fake.respond = { _, _, _ in [] }
        let preset = try await command(process, .set(featureID: CommonFeature.equalizer, value: .choice("bright")), context)
        XCTAssertEqual(preset.status, .rejected, "presets were not advertised")
        let silent = try await command(process, .set(featureID: Catalog.customEqualizerFeature, value: .equalizer(["band1": 3])), context)
        XCTAssertEqual(silent.status, .timedOut, silent.message ?? "")
        let invalid = try await command(process, .set(featureID: Catalog.customEqualizerFeature, value: .equalizer(["band1": 9])), context)
        XCTAssertEqual(invalid.status, .rejected, "ten-band gains are limited to -6...6")

        await fake.lose()
        for try await event in process.peer.events where event.method == WireMethod.sessionStatus {
            XCTAssertEqual(try event.decode(SessionStatus.self).state, .failed)
            break
        }
        let after = try await command(process, .set(featureID: Catalog.customEqualizerFeature, value: .equalizer(["band1": 1])), context)
        XCTAssertEqual(after.status, .rejected)
    }

    func testNoChannelWithoutAnMDRService() async throws {
        let fake = FakeSony()
        let process = try await launch(fake)
        defer { Task { await process.stop() } }
        do {
            _ = try await open(process, model: "sony.wh-1000xm5", services: ["0000110b-0000-1000-8000-00805f9b34fb"])
            XCTFail("Expected refusal")
        } catch {}
        XCTAssertTrue(fake.opened.isEmpty)
    }
}

actor Log {
    var entries: [String] = []
    func add(_ entry: String) { entries.append(entry) }
}

final class CommandGateTests: XCTestCase {
    func waitQueued(_ gate: CommandGate, _ count: Int) async throws {
        for _ in 0..<200 where await gate.queuedCount != count { try await Task.sleep(nanoseconds: 1_000_000) }
        let queued = await gate.queuedCount
        XCTAssertEqual(queued, count)
    }

    func testReleaseHandsOwnershipToTheQueuedWaiterBeforeANewcomer() async throws {
        let gate = CommandGate(), log = Log()
        let owned = await gate.acquire()
        XCTAssertTrue(owned)
        let b = Task {
            guard await gate.acquire() else { return }
            await log.add("B in"); try? await Task.sleep(nanoseconds: 30_000_000); await log.add("B out")
            await gate.release()
        }
        try await waitQueued(gate, 1)
        await gate.release()
        // C arrives right after the release, before B has had a chance to run.
        let c = Task {
            guard await gate.acquire() else { return }
            await log.add("C in"); await log.add("C out")
            await gate.release()
        }
        _ = await (b.value, c.value)
        let entries = await log.entries
        XCTAssertEqual(entries, ["B in", "B out", "C in", "C out"])
    }

    func testCancelledWaiterLeavesTheQueueAndNeverOwnsTheGate() async throws {
        let gate = CommandGate()
        let owned = await gate.acquire()
        XCTAssertTrue(owned)
        let b = Task { await gate.acquire() }
        try await waitQueued(gate, 1)
        b.cancel()
        let bOwned = await b.value
        XCTAssertFalse(bOwned)
        try await waitQueued(gate, 0)
        await gate.release()
        // The gate is free again rather than handed to the cancelled waiter.
        let next = await gate.acquire()
        XCTAssertTrue(next)
        await gate.close()
        let afterClose = Task { await gate.acquire() }
        await gate.release()
        let closed = await afterClose.value
        XCTAssertFalse(closed)
    }
}

final class QueueDeadlineTests: XCTestCase {
    func testCommandWhoseDeadlinePassesInTheQueueIsNeverSent() async throws {
        let fake = FakeSony()
        fake.replay = try Capture.rx("WF-LC900-2.0.3")
        let helper = HelperTests()
        let process = try await helper.launch(fake)
        defer { Task { await process.stop() } }
        let (context, _) = try await helper.open(process, model: Catalog.v2FamilyID, services: [SonyService.v2])
        try await Task.sleep(nanoseconds: 300_000_000)
        // The ACK arrives after B's host deadline, so the session stays healthy throughout.
        fake.respond = { _, seq, _ in [MDRFrame.pack(type: MDRFrame.ack, seq: 1 - seq, payload: [])] }
        fake.replyDelay = 1.5
        let start = fake.lock.withLock { fake.written.count }

        // A waits for a slow ACK; B queues behind it with a short host deadline.
        let a = Task {
            try await helper.command(process, .set(featureID: Catalog.customEqualizerFeature, value: .equalizer(["band1": 3])), context)
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        do {
            _ = try await process.peer.request(WireMethod.command,
                payload: DeviceOperation.set(featureID: Catalog.customEqualizerFeature, value: .equalizer(["band1": -3])),
                context: context, timeout: 0.5, response: CommandResult.self)
            XCTFail("B should miss its deadline")
        } catch {}
        let resultA = try await a.value
        XCTAssertNotEqual(resultA.status, .timedOut, resultA.message ?? "")
        try await Task.sleep(nanoseconds: 2_500_000_000)

        // Only A's set request (and libmdr's retransmissions of it) ever reached the device;
        // libmdr's own follow-up reads use a different command byte.
        let sent = fake.lock.withLock { Array(fake.written[start...]) }
        let data = MDRFrame.unpack(sent).filter { $0.type != MDRFrame.ack }.map(\.payload)
        let setCommand = try XCTUnwrap(data.first?.first)
        let payloads = Set(data.filter { $0.first == setCommand })
        XCTAssertEqual(payloads.count, 1, "a cancelled queued command was staged and sent")
    }
}
