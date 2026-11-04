import XCTest
import HeadphoneCore
import ExtensionProtocol
import ExtensionRuntime
import GalaxyBudsProtocol
@testable import GalaxyBudsProvider

/// Plays the buds' side of the brokered channel. Frames are synthetic, built from the
/// documented layout; they stand in for hardware, they do not prove it.
final class FakeBuds: HostTransportBroker, @unchecked Sendable {
    let lock = NSLock()
    var peer: PipePeer?
    var opened: [String] = []
    var written: [[UInt8]] = []
    var closed = 0
    var onOpen: ((SessionContext, UUID) -> [[UInt8]])?
    var onWrite: (([UInt8]) -> [[UInt8]])?
    /// Delays a write's completion, then fails it, as a wedged or torn-down broker would.
    var failWrite: (([UInt8]) -> TimeInterval?)?
    var eventRevision: UInt64 = 0
    var channel = UUID()

    func open(_ request: TransportOpen, context: SessionContext) async throws -> TransportChannel {
        let channel = UUID()
        let replies: [[UInt8]] = lock.withLock { opened.append(request.serviceID); self.channel = channel; return onOpen?(context, channel) ?? [] }
        // Splits each frame to exercise stream reassembly in the helper.
        Task { for frame in replies { await self.sendSplit(frame, context: context) } }
        return TransportChannel(id: channel)
    }
    func write(_ request: TransportBytes, context: SessionContext) async throws {
        let bytes = [UInt8](request.bytes)
        if let delay = lock.withLock({ failWrite?(bytes) }) {
            lock.withLock { written.append(bytes) }
            try await Task.sleep(nanoseconds: UInt64(delay * 1e9))
            throw IPCError.remote("broker write failed")
        }
        let replies: [[UInt8]] = lock.withLock { written.append(bytes); return onWrite?(bytes) ?? [] }
        Task { for frame in replies { await self.send(Data(frame), context: context) } }
    }
    func close(_ channel: TransportChannel, context: SessionContext) async { lock.withLock { closed += 1 } }
    func closeSession(_ context: SessionContext) async {}

    func sendSplit(_ frame: [UInt8], context: SessionContext) async {
        let cut = frame.count / 3
        await send(Data(frame[..<cut]), context: context)
        await send(Data(frame[cut...]), context: context)
    }
    func send(_ bytes: Data, context: SessionContext) async {
        let (peer, revision, channel) = lock.withLock { eventRevision += 1; return (self.peer, eventRevision, self.channel) }
        try? await peer?.sendEvent(WireMethod.transportBytes, payload: TransportBytes(channelID: channel, bytes: bytes),
                                   context: context, revision: revision)
    }
    func lose(context: SessionContext) async {
        let (peer, revision, channel) = lock.withLock { eventRevision += 1; return (self.peer, eventRevision, self.channel) }
        try? await peer?.sendEvent(WireMethod.transportLost, payload: TransportChannel(id: channel), context: context, revision: revision)
    }
}

func extendedStatus(deviceID: UInt16, revision: UInt8 = 5, noise: UInt8 = 1, touch: UInt8 = 0x8F, eq: UInt8 = 3) -> [UInt8] {
    var p = [UInt8](repeating: 0, count: 26)
    p[0] = revision; p[2] = 64; p[3] = 0; p[6] = 0x13; p[7] = 88; p[9] = eq; p[10] = touch; p[12] = noise
    p[14] = UInt8(deviceID & 0xFF); p[15] = UInt8(deviceID >> 8); p[16] = p[14]; p[17] = p[15]; p[23] = 1
    return FrameCodec.encode(Message(id: MessageID.extendedStatusUpdated, payload: p), framing: .standard)
}

func ack(_ id: UInt8, _ value: UInt8) -> [UInt8] {
    FrameCodec.encode(Message(id: MessageID.acknowledgement, payload: [id, value]), framing: .standard)
}

final class Issued: @unchecked Sendable {
    var started = false
    var task: Task<CommandResult, Error>?
}

final class HelperTests: XCTestCase {
    let compatibility = HostCompatibility(version: .init(1, 0, 0), osVersion: .init(14, 0, 0), architecture: "arm64")
    /// The build script points this at the assembled bundle's executable after signing.
    var helper: URL {
        if let path = ProcessInfo.processInfo.environment["GALAXY_BUDS_HELPER"] { return URL(fileURLWithPath: path) }
        return Bundle(for: HelperTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("GalaxyBudsExtension")
    }

    func testHelperHandshakesAndStopsOnEOF() async throws {
        let process = try await launch(FakeBuds())
        XCTAssertTrue(process.isRunning)
        await process.stop()
        for _ in 0..<40 where process.isRunning { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertFalse(process.isRunning)
    }

    func launch(_ buds: FakeBuds) async throws -> ExtensionProcess {
        let process = try await ExtensionProcess.launch(executable: helper, manifest: Catalog.manifest,
                                                        compatibility: compatibility, broker: buds)
        buds.peer = process.peer
        return process
    }

    func open(_ process: ExtensionProcess, model: String, services: [String]) async throws -> (SessionContext, DeviceSnapshot) {
        let context = SessionContext(instanceID: process.instanceID, sessionID: UUID(), deviceID: "aa-bb")
        await process.peer.setSession(context)
        let snapshot = try await process.peer.request(WireMethod.openSession,
            payload: OpenSession(context: context, device: .init(id: "aa-bb", name: "Renamed by user", serviceIDs: services),
                                 modelID: model), timeout: 8, response: DeviceSnapshot.self)
        return (context, snapshot)
    }

    func command(_ process: ExtensionProcess, _ operation: DeviceOperation, _ context: SessionContext) async throws -> CommandResult {
        try await process.peer.request(WireMethod.command, payload: operation, context: context, timeout: 8, response: CommandResult.self)
    }

    func testFamilyMatchRefinesToReportedModelAndWritesAreAcknowledged() async throws {
        let buds = FakeBuds()
        buds.onOpen = { _, _ in [extendedStatus(deviceID: 340)] }
        buds.onWrite = { frame in
            // Echo the requested noise mode, as the acknowledgement layout describes.
            frame[3] == MessageID.noiseControls ? [ack(MessageID.noiseControls, frame[4])] : []
        }
        let process = try await launch(buds)
        defer { Task { await process.stop() } }
        let (context, snapshot) = try await open(process, model: Catalog.sppNewFamilyID, services: [ServiceUUID.sppNew.uppercased()])
        XCTAssertEqual(buds.opened, [ServiceUUID.sppNew])
        XCTAssertEqual(snapshot.profile.id, "samsung.galaxy-buds3-pro")
        XCTAssertEqual(snapshot.profile.verification, .untested)
        XCTAssertEqual(snapshot.components.map(\.batteryPercent), [64, 0, 88])
        XCTAssertEqual(snapshot.components[0].wearing, true)
        XCTAssertEqual(snapshot.components[1].placement, .docked)
        let noise = snapshot.features.first { $0.id == CommonFeature.noiseControl }
        XCTAssertEqual(noise?.value, .choice("noiseCancelling"))
        XCTAssertEqual(snapshot.features.first { $0.id == CommonFeature.equalizer }?.value, .choice("dynamic"))
        XCTAssertEqual(snapshot.features.first { $0.id == CommonFeature.touchControls }?.value, .boolean(true))
        XCTAssertFalse(snapshot.profile.features.contains { $0.id == Catalog.ambientLevelFeature })

        let result = try await command(process, .set(featureID: CommonFeature.noiseControl, value: .choice("ambient")), context)
        XCTAssertEqual(result.status, .confirmed)
        XCTAssertEqual(buds.written.last, Command.noiseMode(.ambient).frame(framing: .standard, capabilities: nil))

        buds.onWrite = { _ in [ack(MessageID.noiseControls, 0)] }
        let mismatch = try await command(process, .set(featureID: CommonFeature.noiseControl, value: .choice("ambient")), context)
        XCTAssertEqual(mismatch.status, .rejected)

        let unsupported = try await command(process, .set(featureID: CommonFeature.equalizer, value: .choice("custom")), context)
        XCTAssertEqual(unsupported.status, .rejected)
        let writesBefore = buds.written.count
        let refresh = try await command(process, .refresh(featureIDs: []), context)
        XCTAssertEqual(refresh.status, .rejected)
        XCTAssertEqual(buds.written.count, writesBefore)
    }

    func testStatusReportConfirmsAndSilenceTimesOut() async throws {
        let buds = FakeBuds()
        buds.onOpen = { _, _ in [extendedStatus(deviceID: 313, revision: 5)] }
        buds.onWrite = { frame in
            // Touch lock has no value echo; the following status report is the evidence.
            frame[3] == MessageID.lockTouchpad ? [ack(MessageID.lockTouchpad, 0), extendedStatus(deviceID: 313, revision: 5, touch: 0x0F)] : []
        }
        let process = try await launch(buds)
        defer { Task { await process.stop() } }
        let (context, snapshot) = try await open(process, model: Catalog.sppNewFamilyID, services: [ServiceUUID.sppNew])
        XCTAssertEqual(snapshot.profile.id, "samsung.galaxy-buds2")
        let lock = try await command(process, .set(featureID: CommonFeature.touchControls, value: .boolean(false)), context)
        XCTAssertEqual(lock.status, .confirmed)
        // Buds2 revision 5: advanced payload without the call bits, gesture bits preserved.
        XCTAssertEqual(Array(buds.written.last![3..<9]), [MessageID.lockTouchpad, 0, 1, 1, 1, 1])

        buds.onWrite = { _ in [] }
        let silent = try await command(process, .set(featureID: Catalog.ambientLevelFeature, value: .number(2)), context)
        XCTAssertEqual(silent.status, .timedOut)
        let outOfRange = try await command(process, .set(featureID: Catalog.ambientLevelFeature, value: .number(3)), context)
        XCTAssertEqual(outOfRange.status, .rejected)
        let find = try await command(process, .find(componentIDs: ["left", "right"], active: true), context)
        XCTAssertEqual(find.status, .accepted)
        XCTAssertEqual(buds.written.last, Command.findStart.frame(framing: .standard, capabilities: nil))
        let partial = try await command(process, .find(componentIDs: ["left"], active: true), context)
        XCTAssertEqual(partial.status, .rejected)
    }

    func testLateAcknowledgementIsNeverReassignedToTheNextCommand() async throws {
        let buds = FakeBuds()
        buds.onOpen = { _, _ in [extendedStatus(deviceID: 340, noise: 1)] }
        buds.onWrite = { _ in [] }
        let process = try await launch(buds)
        defer { Task { await process.stop() } }
        let (context, _) = try await open(process, model: Catalog.sppNewFamilyID, services: [ServiceUUID.sppNew])
        let ambient = DeviceOperation.set(featureID: CommonFeature.noiseControl, value: .choice("ambient"))

        // A goes unacknowledged within the deadline.
        let first = try await command(process, ambient, context)
        XCTAssertEqual(first.status, .timedOut)
        // B asks for the same value; the buds now send what may be A's late echo of it.
        buds.onWrite = { _ in [ack(MessageID.noiseControls, NoiseMode.ambient.rawValue)] }
        let same = try await command(process, ambient, context)
        XCTAssertEqual(same.status, .accepted, "a late same-value ACK must not confirm B")
        // C asks for off; an echo of the earlier ambient request must not reject it either.
        let off = DeviceOperation.set(featureID: CommonFeature.noiseControl, value: .choice("off"))
        let different = try await command(process, off, context)
        XCTAssertEqual(different.status, .accepted, "a late different-value ACK must not reject C")
        // Only a fresh status report can confirm commands for this message ID now.
        buds.onWrite = { _ in [ack(MessageID.noiseControls, 0), extendedStatus(deviceID: 340, noise: 0)] }
        let reported = try await command(process, off, context)
        XCTAssertEqual(reported.status, .confirmed)
        // Other message IDs keep trusting their own acknowledgements.
        buds.onWrite = { frame in frame[3] == MessageID.equalizer ? [ack(MessageID.equalizer, frame[4])] : [] }
        let eq = try await command(process, .set(featureID: CommonFeature.equalizer, value: .choice("soft")), context)
        XCTAssertEqual(eq.status, .confirmed)
    }

    func testReportConfirmedCommandRetiresItsIDBeforeTheNextCommandStarts() async throws {
        // The race needs B to reach the helper in the same burst as A's confirming report,
        // so it is repeated across fresh helpers.
        for _ in 0..<4 {
            let buds = FakeBuds()
            buds.onOpen = { _, _ in [extendedStatus(deviceID: 340, noise: 1)] }
            let process = try await launch(buds)
            let (context, _) = try await open(process, model: Catalog.sppNewFamilyID, services: [ServiceUUID.sppNew])
            let ambient = DeviceOperation.set(featureID: CommonFeature.noiseControl, value: .choice("ambient"))
            let peer = process.peer
            let issued = Issued()
            buds.onWrite = { [unowned buds] frame in
                guard frame[3] == MessageID.noiseControls, !issued.started else { return [] }
                issued.started = true
                // B's own write gets what may be A's late echo of the same value.
                buds.onWrite = { _ in [ack(MessageID.noiseControls, NoiseMode.ambient.rawValue)] }
                Task {
                    // A is settled by a status report without an ACK; B follows immediately.
                    await buds.send(Data(extendedStatus(deviceID: 340, noise: 2)), context: context)
                    issued.task = Task { try await peer.request(WireMethod.command, payload: ambient, context: context,
                                                                timeout: 8, response: CommandResult.self) }
                }
                return []
            }
            let a = try await command(process, ambient, context)
            XCTAssertEqual(a.status, .confirmed)
            for _ in 0..<100 where issued.task == nil { try await Task.sleep(nanoseconds: 10_000_000) }
            let second = try await XCTUnwrap(issued.task).value
            XCTAssertEqual(second.status, .accepted, "a late ACK for A must not confirm B")
            await process.stop()
        }
    }

    func testUncertainWriteFailureRetiresWithoutErasingANewerCommand() async throws {
        let buds = FakeBuds()
        buds.onOpen = { _, _ in [extendedStatus(deviceID: 340, noise: 1)] }
        let process = try await launch(buds)
        defer { Task { await process.stop() } }
        let (context, _) = try await open(process, model: Catalog.sppNewFamilyID, services: [ServiceUUID.sppNew])
        let ambient = DeviceOperation.set(featureID: CommonFeature.noiseControl, value: .choice("ambient"))
        let off = DeviceOperation.set(featureID: CommonFeature.noiseControl, value: .choice("off"))

        // A's write fails outright: its bytes may still have reached the buds.
        buds.failWrite = { _ in 0 }
        let failed = try await command(process, ambient, context)
        XCTAssertEqual(failed.status, .rejected)
        buds.failWrite = nil
        buds.onWrite = { _ in [ack(MessageID.noiseControls, NoiseMode.ambient.rawValue)] }
        let afterFailure = try await command(process, ambient, context)
        XCTAssertEqual(afterFailure.status, .accepted, "a late ACK for the failed write must not confirm")

        // C's write hangs and then fails; D supersedes C meanwhile. D's confirming report only
        // arrives after C's failure, so an older command clearing pending would strand D.
        buds.failWrite = { frame in frame[4] == NoiseMode.ambient.rawValue ? 0.6 : nil }
        buds.onWrite = { [unowned buds] _ in
            Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                await buds.send(Data(extendedStatus(deviceID: 340, noise: 0)), context: context)
            }
            return []
        }
        let c = Task { try await self.command(process, ambient, context) }
        try await Task.sleep(nanoseconds: 200_000_000)
        let d = try await command(process, off, context)
        XCTAssertEqual(d.status, .confirmed, "D must stay pending through C's failure")
        let cResult = try await c.value
        XCTAssertEqual(cResult.status, .superseded)

        // Host deadline cancels a write in flight: cancelled, and the ID stays retired.
        buds.failWrite = { _ in 2.0 }
        do {
            _ = try await process.peer.request(WireMethod.command, payload: off, context: context, timeout: 0.3, response: CommandResult.self)
            XCTFail("expected the host deadline")
        } catch {}
        try await Task.sleep(nanoseconds: 2_200_000_000)
        buds.failWrite = nil
        buds.onWrite = { _ in [ack(MessageID.noiseControls, 0)] }
        let afterCancel = try await command(process, off, context)
        XCTAssertEqual(afterCancel.status, .accepted)
    }

    func testAcceptedFindNeverClaimsRinging() async throws {
        let buds = FakeBuds()
        buds.onOpen = { _, _ in [extendedStatus(deviceID: 355)] }
        buds.onWrite = { frame in frame[3] == MessageID.findMyEarbudsStart ? [ack(MessageID.findMyEarbudsStart, 0), extendedStatus(deviceID: 355)] : [] }
        let process = try await launch(buds)
        defer { Task { await process.stop() } }
        let (context, snapshot) = try await open(process, model: Catalog.sppNewFamilyID, services: [ServiceUUID.sppNew])
        XCTAssertNil(snapshot.features.first { $0.id == CommonFeature.find }?.value)
        let find = try await command(process, .find(componentIDs: ["left", "right"], active: true), context)
        XCTAssertEqual(find.status, .accepted)
        // The status report published after the request still claims nothing about ringing.
        let published = try await firstEvent(process, method: WireMethod.snapshot, as: DeviceSnapshot.self)
        let state = try XCTUnwrap(published.features.first { $0.id == CommonFeature.find })
        XCTAssertNil(state.value)
    }

    func testOutOfScopeModelIsRefusedAndChannelClosed() async throws {
        let buds = FakeBuds()
        buds.onOpen = { _, _ in [extendedStatus(deviceID: 330)] }
        let process = try await launch(buds)
        defer { Task { await process.stop() } }
        do {
            _ = try await open(process, model: Catalog.sppNewFamilyID, services: [ServiceUUID.sppNew])
            XCTFail("Galaxy Buds FE must not open")
        } catch {
            XCTAssertTrue(String(describing: error).contains("Galaxy Buds FE"))
        }
        XCTAssertGreaterThanOrEqual(buds.closed, 1)
    }

    func testNoChannelIsOpenedForAServiceTheDeviceDoesNotExpose() async throws {
        let buds = FakeBuds()
        let process = try await launch(buds)
        defer { Task { await process.stop() } }
        do {
            _ = try await open(process, model: "samsung.galaxy-buds-pro", services: [ServiceUUID.sppNew])
            XCTFail("Expected refusal")
        } catch {}
        XCTAssertTrue(buds.opened.isEmpty)
    }

    func testTransportLossPublishesFailedStatus() async throws {
        let buds = FakeBuds()
        buds.onOpen = { _, _ in [extendedStatus(deviceID: 355)] }
        let process = try await launch(buds)
        defer { Task { await process.stop() } }
        let (context, snapshot) = try await open(process, model: Catalog.sppNewFamilyID, services: [ServiceUUID.sppNew])
        XCTAssertEqual(snapshot.profile.id, "samsung.galaxy-buds4")
        await buds.lose(context: context)
        let status = try await firstEvent(process, method: WireMethod.sessionStatus, as: SessionStatus.self)
        XCTAssertEqual(status.state, .failed)
        let after = try await command(process, .set(featureID: CommonFeature.touchControls, value: .boolean(true)), context)
        XCTAssertEqual(after.status, .rejected)
    }

    func testUnconfirmedDeviceStaysOnBatteryOnlyFamilyProfile() async throws {
        let buds = FakeBuds()
        buds.onOpen = { _, _ in [extendedStatus(deviceID: 0)] }
        let process = try await launch(buds)
        defer { Task { await process.stop() } }
        let (context, snapshot) = try await open(process, model: Catalog.sppNewFamilyID, services: [ServiceUUID.sppNew])
        XCTAssertEqual(snapshot.profile.id, Catalog.sppNewFamilyID)
        XCTAssertTrue(snapshot.profile.features.isEmpty)
        XCTAssertEqual(snapshot.components.first?.batteryPercent, 64)
        let write = try await command(process, .set(featureID: CommonFeature.noiseControl, value: .choice("off")), context)
        XCTAssertEqual(write.status, .rejected)
        XCTAssertTrue(buds.written.isEmpty)
    }

    func firstEvent<T: Decodable>(_ process: ExtensionProcess, method: String, as type: T.Type) async throws -> T {
        for try await event in process.peer.events where event.method == method { return try event.decode(T.self) }
        throw IPCError.closed
    }
}

final class ManifestTests: XCTestCase {
    func testCheckedInResourcesMatchTheCatalog() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let manifest = try Data(contentsOf: root.appendingPathComponent("Resources/extension-manifest.json"))
        XCTAssertEqual(manifest, try encoder.encode(Catalog.manifest), "Run Scripts/build-manufacturer-extensions.sh --resources-only")
        let matrix = try Data(contentsOf: root.appendingPathComponent("Resources/support-matrix.json"))
        XCTAssertEqual(matrix, try encoder.encode(SupportMatrix.current))
    }

    func testCatalogHonesty() throws {
        let manifest = Catalog.manifest
        XCTAssertTrue(manifest.models.allSatisfy { $0.verification == .untested })
        XCTAssertTrue(manifest.models.flatMap(\.features).allSatisfy { $0.verification == .experimental })
        XCTAssertFalse(manifest.models.contains { $0.id.contains("-fe") || $0.id.contains("core") })
        XCTAssertFalse(SupportMatrix.current.models.contains { $0.hardwareVerification != "none" })
        for feature in manifest.models.flatMap(\.features) {
            XCTAssertTrue(feature.id.hasPrefix("common.") || feature.id.hasPrefix(manifest.id + "."))
        }
        // The standard SPP UUID alone must never auto-match a Samsung profile.
        XCTAssertFalse(manifest.matchingRules.contains { $0.serviceIDs == [ServiceUUID.standardSPP] })
        let artwork = manifest.models.flatMap { [$0.menuBarArtwork, $0.popupArtwork] + $0.components.flatMap { [$0.menuBarArtwork, $0.popupArtwork] } }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for reference in artwork.compactMap({ $0 }) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Resources/" + reference.path).path), reference.path)
        }
    }
}
