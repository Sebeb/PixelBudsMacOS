import XCTest
import HeadphoneCore
import ExtensionProtocol
import ExtensionRuntime

final class ContractTests: XCTestCase {
    func testRetryHintPreservesLegacyCommandResults() throws {
        let legacy = Data(#"{"status":"rejected","message":"Unavailable"}"#.utf8)
        let oldResult = try JSONDecoder().decode(CommandResult.self, from: legacy)
        XCTAssertFalse(oldResult.retryable)
        let transient = CommandResult(status: .rejected, message: "Try again", retryable: true)
        let decoded = try JSONDecoder().decode(CommandResult.self, from: JSONEncoder().encode(transient))
        XCTAssertTrue(decoded.retryable)
        XCTAssertEqual(decoded.status, .rejected)
        XCTAssertFalse(CommandResult(status: .confirmed).retryable)
    }
    func testDistinctTopologyUnknownValueAndAvailabilityRoundTrip() throws {
        let profiles = [
            ModelProfile(id: "headset", manufacturer: "Fixture", name: "Headset", verification: .untested,
                         components: [.init(id: "headset", role: .headset, name: "Headset")], features: []),
            ModelProfile(id: "buds", manufacturer: "Fixture", name: "Buds", verification: .experimental,
                         components: [.init(id: "left", role: .left, name: "Left"), .init(id: "case", role: .caseUnit, name: "Case")],
                         features: [.init(id: "org.example.fixture.wind", name: "Wind", verification: .experimental,
                                          access: .writeOnly, editor: .toggle)])
        ]
        for profile in profiles {
            let snapshot = DeviceSnapshot(context: .init(instanceID: UUID(), sessionID: UUID(), deviceID: "test"),
                profile: profile, revision: 1, components: [.init(id: profile.components[0].id, batteryPercent: 0)],
                features: [.init(id: "org.example.fixture.wind", availability: .blocked(reason: "Wear device"))])
            XCTAssertEqual(try JSONDecoder().decode(DeviceSnapshot.self, from: JSONEncoder().encode(snapshot)), snapshot)
            XCTAssertNil(snapshot.features[0].value)
            XCTAssertEqual(snapshot.components[0].batteryPercent, 0)
            XCTAssertNil(snapshot.components[0].wearing)
        }
    }
    func testCompatibilityAndNamesAreNotIdentity() throws {
        var manifest = fixtureManifest()
        XCTAssertEqual(try compatibility.negotiate(manifest), 1)
        manifest.requiredServices = ["unknown.required"]
        XCTAssertThrowsError(try compatibility.negotiate(manifest))
        manifest.requiredServices = []; manifest.protocolVersions = [2]
        XCTAssertThrowsError(try compatibility.negotiate(manifest))
        XCTAssertTrue(MatchRule(modelID: "test", manufacturerID: "00E0", productID: "300A", serviceIDs: ["ABC-DEF"])
            .matches(.init(id: "test", name: "Personal name", manufacturerID: "00e0", productID: "300a", serviceIDs: ["abc-def"])))
        XCTAssertFalse(MatchRule(modelID: "test").matches(.init(id: "1", name: "Pixel Buds")))
    }
    func testFragmentedCoalescedFramesAndSizeRejection() throws {
        let envelope = WireEnvelope(instanceID: UUID(), kind: .request, method: "test")
        let encoded = try FrameDecoder.encode(envelope)
        var decoder = FrameDecoder()
        XCTAssertTrue(try decoder.append(encoded.prefix(3)).isEmpty)
        let messages = try decoder.append(encoded.dropFirst(3) + encoded)
        XCTAssertEqual(messages.map(\.id), [envelope.id, envelope.id])
        XCTAssertFalse(decoder.hasPartialFrame)
        XCTAssertThrowsError(try decoder.append(Data([255, 255, 255, 255])))
    }
    func testRealChildHandshakeSessionDeadlineCrashAndCleanup() async throws {
        let child = try await launchFixture()
        let context = SessionContext(instanceID: child.instanceID, sessionID: UUID(), deviceID: "fixture")
        await child.peer.setSession(context)
        let snapshot: DeviceSnapshot = try await child.peer.request(WireMethod.openSession,
            payload: OpenSession(context: context, device: .init(id: "fixture", name: "Test"), modelID: "fixture.headset"),
            response: DeviceSnapshot.self)
        XCTAssertEqual(snapshot.context, context)
        XCTAssertEqual(snapshot.components.first?.batteryPercent, 0)
        do {
            let _: CommandResult = try await child.peer.request(WireMethod.command,
                payload: DeviceOperation.refresh(featureIDs: ["hang"]), context: context, timeout: 0.03, response: CommandResult.self)
            XCTFail("Expected deadline")
        } catch { XCTAssertEqual(error as? IPCError, .timedOut) }
        let result: CommandResult = try await child.peer.request(WireMethod.command,
            payload: DeviceOperation.set(featureID: "test", value: .boolean(true)), context: context, response: CommandResult.self)
        XCTAssertEqual(result.status, .confirmed)
        do {
            let _: CommandResult = try await child.peer.request(WireMethod.command,
                payload: DeviceOperation.refresh(featureIDs: ["crash"]), context: context, response: CommandResult.self)
            XCTFail("Expected crash cleanup")
        } catch { XCTAssertEqual(error as? IPCError, .closed) }
        await child.stop()
    }
    func testImmediatePeerCloseDoesNotRaceDescriptorAccess() async throws {
        for _ in 0..<100 {
            let incoming = Pipe(), outgoing = Pipe()
            let peer = PipePeer(input: incoming.fileHandleForReading, output: outgoing.fileHandleForWriting, instanceID: UUID())
            await peer.start()
            await peer.close()
            try incoming.fileHandleForWriting.close()
            try outgoing.fileHandleForReading.close()
        }
    }
    func testOwnedChildStopsWhenPeerCloses() async throws {
        let child = try await launchFixture()
        await child.peer.close()
        for _ in 0..<40 where child.isRunning { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertFalse(child.isRunning)
    }
}

let compatibility = HostCompatibility(version: .init(1, 0, 0), osVersion: .init(14, 0, 0), architecture: "arm64")
func fixtureManifest() -> ExtensionManifest {
    .init(id: "org.example.fixture", publisherID: "fixture", name: "Fixture", version: .init(1, 0, 0),
          transportServices: ["fixture.service"], executable: "Fixture", models: [.init(id: "fixture.headset", manufacturer: "Fixture", name: "Test Headset",
          verification: .untested, components: [.init(id: "headset", role: .headset, name: "Headset")], features: [])])
}
func launchFixture(broker: (any HostTransportBroker)? = nil) async throws -> ExtensionProcess {
    let executable = Bundle(for: ContractTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ExtensionFixture")
    return try await ExtensionProcess.launch(executable: executable, manifest: fixtureManifest(), compatibility: compatibility, broker: broker)
}
