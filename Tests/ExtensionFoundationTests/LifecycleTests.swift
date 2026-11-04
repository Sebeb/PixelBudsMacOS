import XCTest
import Darwin
import HeadphoneCore
import ExtensionProtocol
import ExtensionRuntime

final class LifecycleTests: XCTestCase {
    func testReceiverEnforcesDeadlineWithoutCallerCancellation() async throws {
        let input = Pipe(), output = Pipe(), instance = UUID()
        let peer = PipePeer(input: input.fileHandleForReading, output: output.fileHandleForWriting, instanceID: instance)
        await peer.start { _ in
            try await Task.sleep(nanoseconds: 60_000_000_000)
            return Data()
        }
        let request = WireEnvelope(instanceID: instance, kind: .request, method: "slow", deadline: Date().addingTimeInterval(0.03))
        try input.fileHandleForWriting.write(contentsOf: FrameDecoder.encode(request))
        var descriptor = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        let ready = poll(&descriptor, 1, 2000)
        XCTAssertGreaterThan(ready, 0)
        if ready > 0 {
            var bytes = [UInt8](repeating: 0, count: 65536)
            let count = Darwin.read(descriptor.fd, &bytes, bytes.count)
            var decoder = FrameDecoder()
            let messages = try decoder.append(Data(bytes.prefix(max(0, count))))
            XCTAssertEqual(messages.first?.id, request.id)
            XCTAssertEqual(messages.first?.errorCode, "timedOut")
        }
        await peer.close()
        try input.fileHandleForWriting.close(); try output.fileHandleForReading.close()
    }
    func testCallerCancellationAndReplacementRejectLateSessionWork() async throws {
        let child = try await launchFixture()
        let a = SessionContext(instanceID: child.instanceID, sessionID: UUID(), deviceID: "same-device")
        await child.peer.setSession(a)
        let _: DeviceSnapshot = try await child.peer.request(WireMethod.openSession,
            payload: OpenSession(context: a, device: .init(id: a.deviceID, name: "Fixture"), modelID: "fixture.headset"), response: DeviceSnapshot.self)
        let pending = Task {
            try await child.peer.request(WireMethod.command, payload: DeviceOperation.refresh(featureIDs: ["hang"]),
                                         context: a, response: CommandResult.self)
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        pending.cancel()
        do { _ = try await pending.value; XCTFail("Cancellation") } catch { XCTAssertTrue(error is CancellationError) }
        let replaced = Task {
            try await child.peer.request(WireMethod.command, payload: DeviceOperation.refresh(featureIDs: ["hang"]),
                                         context: a, response: CommandResult.self)
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        let newA = SessionContext(instanceID: child.instanceID, sessionID: UUID(), deviceID: a.deviceID)
        await child.peer.setSession(newA)
        do { _ = try await replaced.value; XCTFail("Stale context") } catch { XCTAssertEqual(error as? IPCError, .staleSession) }
        do {
            let _: CommandResult = try await child.peer.request(WireMethod.command, payload: DeviceOperation.refresh(featureIDs: []),
                                                                context: a, response: CommandResult.self)
            XCTFail("Old A must not address new A")
        } catch { XCTAssertEqual(error as? IPCError, .staleSession) }
        await child.stop()
    }
    func testEventsFenceContextAndRevision() async throws {
        let aToB = Pipe(), bToA = Pipe(), instance = UUID()
        let a = PipePeer(input: bToA.fileHandleForReading, output: aToB.fileHandleForWriting, instanceID: instance)
        let b = PipePeer(input: aToB.fileHandleForReading, output: bToA.fileHandleForWriting, instanceID: instance)
        await a.start(); await b.start()
        let old = SessionContext(instanceID: instance, sessionID: UUID(), deviceID: "same")
        let current = SessionContext(instanceID: instance, sessionID: UUID(), deviceID: "same")
        await a.setSession(current); await b.setSession(old)
        let received = Task { () throws -> [UInt64] in
            var revisions: [UInt64] = []
            for try await event in a.events {
                revisions.append(event.revision!)
                if revisions.count == 2 { return revisions }
            }
            return revisions
        }
        try await b.sendEvent("test", payload: Empty(), context: old, revision: 99)
        await b.setSession(current)
        try await b.sendEvent("test", payload: Empty(), context: current, revision: 2)
        try await b.sendEvent("test", payload: Empty(), context: current, revision: 1)
        try await b.sendEvent("test", payload: Empty(), context: current, revision: 2)
        try await b.sendEvent("test", payload: Empty(), context: current, revision: 3)
        let result = try await received.value
        XCTAssertEqual(result, [2, 3])
        await a.close(); await b.close()
    }
    func testProcessEOFClosesBrokerChannels() async throws {
        let broker = RecordingBroker()
        let child = try await launchFixture(broker: broker)
        let context = SessionContext(instanceID: child.instanceID, sessionID: UUID(), deviceID: "broker")
        await child.peer.setSession(context)
        let _: DeviceSnapshot = try await child.peer.request(WireMethod.openSession,
            payload: OpenSession(context: context, device: .init(id: "broker", name: "Fixture"), modelID: "fixture.headset"), response: DeviceSnapshot.self)
        await child.stop()
        for _ in 0..<50 {
            if await broker.closedContexts.contains(context) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let opened = await broker.openedContexts, closed = await broker.closedContexts
        XCTAssertEqual(opened, [context]); XCTAssertEqual(closed, [context])
    }
    func testSDKInputEOFStopsProcessEvenWhenProviderCleanupHangs() async throws {
        let child = Process(), input = Pipe(), output = Pipe(), instance = UUID()
        child.executableURL = Bundle(for: ContractTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ExtensionFixture")
        child.arguments = ["--extension-instance", instance.uuidString]
        child.standardInput = input; child.standardOutput = output; child.standardError = FileHandle.nullDevice
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        try input.fileHandleForReading.close(); try output.fileHandleForWriting.close()
        let peer = PipePeer(input: output.fileHandleForReading, output: input.fileHandleForWriting, instanceID: instance)
        await peer.start()
        let _: HandshakeReply = try await peer.request(WireMethod.handshake,
            payload: Handshake(instanceID: instance, extensionID: fixtureManifest().id, version: .init(1, 0, 0), protocolVersions: [1], services: []),
            response: HandshakeReply.self)
        let context = SessionContext(instanceID: instance, sessionID: UUID(), deviceID: "slow-close")
        await peer.setSession(context)
        let _: DeviceSnapshot = try await peer.request(WireMethod.openSession,
            payload: OpenSession(context: context, device: .init(id: context.deviceID, name: "Fixture"), modelID: "fixture.headset"), response: DeviceSnapshot.self)
        // No host supervisor or termination callback exists in this test. EOF alone owns shutdown.
        await peer.close()
        for _ in 0..<80 where child.isRunning { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertFalse(child.isRunning)
        if !child.isRunning { XCTAssertEqual(child.terminationStatus, 0) }
    }
}
private actor RecordingBroker: HostTransportBroker {
    var openedContexts: [SessionContext] = []
    var closedContexts: [SessionContext] = []
    func open(_ request: TransportOpen, context: SessionContext) async throws -> TransportChannel {
        openedContexts.append(context); return .init(id: UUID())
    }
    func write(_ request: TransportBytes, context: SessionContext) async throws {}
    func close(_ channel: TransportChannel, context: SessionContext) async {}
    func closeSession(_ context: SessionContext) async { closedContexts.append(context) }
}
