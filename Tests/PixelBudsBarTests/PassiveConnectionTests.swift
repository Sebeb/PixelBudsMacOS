import XCTest
@testable import PixelBudsBar

@MainActor
final class PassiveConnectionTests: XCTestCase {
    private func model(connected: Bool = false, attempt: @escaping (Bool) async -> (Bool, Error?)) -> BudsViewModel {
        let name = "PassiveConnectionTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return BudsViewModel(defaults: defaults, discoverDevices: {
            [PairedBuds(id: "fixture", name: "Buds", model: .gen2, connected: connected),
             PairedBuds(id: "other", name: "Other", model: .gen1, connected: false)]
        }, sessionAttempt: attempt)
    }

    func testStartupRefreshRecoveryAndRaycastNeverOpenDisconnectedDevice() async throws {
        var attempts = 0
        let model = model { _ in attempts += 1; return (false, nil) }
        model.bootstrapBackgroundMonitoring()
        model.refreshPairedDevices()
        model.acquireConnection()
        model.forceReconnect()
        model.selectDevice("other")
        do {
            try await model.performRaycastCommand(.noiseCancellation, deadline: Date().addingTimeInterval(0.15))
            XCTFail("Disconnected commands must expire without connecting")
        } catch {}
        XCTAssertEqual(attempts, 0)
        XCTAssertEqual(model.connectionState, .idle)
        model.releaseConnection()
        model.releaseConnection()
    }

    func testExplicitConnectAuthorizesOnlyOneAttempt() async throws {
        var authorizations: [Bool] = []
        let model = model { explicit in authorizations.append(explicit); return (false, nil) }
        model.acquireConnection()
        try await Task.sleep(for: .milliseconds(30))
        model.connectSelectedDevice()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(authorizations, [true])
        try await Task.sleep(for: .seconds(2.1))
        XCTAssertEqual(authorizations, [true])
        XCTAssertEqual(model.connectionState, .idle)
        model.releaseConnection()
    }

    func testConnectedDevicesStillOpenMonitoringWithoutAuthorization() async throws {
        var authorizations: [Bool] = []
        let model = model(connected: true) { explicit in authorizations.append(explicit); return (false, nil) }
        model.acquireConnection()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(authorizations, [false])
        model.releaseConnection()
    }

    func testBackgroundRecoveryPublishesFreshBluetoothStatus() async throws {
        let name = "BluetoothStatusTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var connected = false
        let attempted = expectation(description: "monitoring resumed")
        let model = BudsViewModel(defaults: defaults, discoverDevices: {
            [PairedBuds(id: "fixture", name: "Buds", model: .gen2, connected: connected)]
        }, sessionAttempt: { _ in
            attempted.fulfill()
            try? await Task.sleep(for: .seconds(60))
            return (true, nil)
        })
        model.acquireConnection()
        defer { model.releaseConnection() }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(model.nativeConnected)
        connected = true
        await fulfillment(of: [attempted], timeout: 2)
        XCTAssertTrue(model.nativeConnected)
        XCTAssertTrue(model.pairedDevices[0].connected)
    }

    func testDropWaitsForExternalConnectionBeforeRecovering() async throws {
        let name = "PassiveDropTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var connected = true
        var attempts = 0
        let model = BudsViewModel(defaults: defaults, discoverDevices: {
            [PairedBuds(id: "fixture", name: "Buds", model: .gen2, connected: connected)]
        }, sessionAttempt: { explicit in
            XCTAssertFalse(explicit)
            attempts += 1
            connected = false
            return (true, nil)
        })
        model.acquireConnection()
        try await Task.sleep(for: .seconds(1.2))
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(model.connectionState, .idle)
        XCTAssertFalse(model.nativeConnected)
        connected = true
        model.forceReconnect()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(attempts, 2)
        model.releaseConnection()
    }

}
