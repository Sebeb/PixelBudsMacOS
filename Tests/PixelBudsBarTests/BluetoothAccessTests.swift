import XCTest
import BluetoothIO
@testable import PixelBudsBar

@MainActor
final class BluetoothAccessTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "BluetoothAccessTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testRequestIsExplicitIdempotentAndResolvesThroughCallback() {
        var authorization = BluetoothAuthorization.notDetermined
        var reads = 0, requests = 0
        var callback: (() -> Void)?
        let access = BluetoothAccess(read: { reads += 1; return authorization }, request: { requests += 1; callback = $0 })
        XCTAssertEqual(reads, 0)
        access.refresh()
        XCTAssertEqual(requests, 0)
        access.allow(); access.allow(); access.refresh()
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(access.state, .requesting)
        authorization = .allowed
        callback?()
        XCTAssertEqual(access.state, .allowed)
        access.allow()
        XCTAssertEqual(requests, 1)
        authorization = .denied
        access.refresh()
        XCTAssertEqual(access.state, .denied)
    }

    func testExplicitRetryRenewsPendingRequestAndRechecksAuthorization() {
        var authorization = BluetoothAuthorization.notDetermined
        var requests = 0
        let access = BluetoothAccess(read: { authorization }, request: { _ in requests += 1 })
        access.allow()
        access.refresh(); access.allow()
        XCTAssertEqual(requests, 1)
        access.retry()
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(access.state, .requesting)
        authorization = .allowed
        access.retry()
        XCTAssertEqual(access.state, .allowed)
        XCTAssertEqual(requests, 2)
    }

    func testRuntimeLossRefreshesSharedControllerAndRegainResumesMonitoring() async {
        var authorization = BluetoothAuthorization.allowed
        let access = BluetoothAccess(read: { authorization }, request: { _ in XCTFail() })
        var reads = 0, losses = 0
        let model = BudsViewModel(defaults: defaults(), bluetoothAllowed: false, authorizationAllowed: { authorization == .allowed }, discoverDevices: {
            reads += 1
            return [PairedBuds(id: "fixture", name: "Saved", model: .gen1, connected: false)]
        })
        var transitions: [Bool] = []
        access.changed = { [weak model] allowed in transitions.append(allowed); model?.setBluetoothAllowed(allowed) }
        model.bluetoothAuthorizationLost = { losses += 1; access.refresh() }
        access.refresh()
        model.acquireConnection()
        authorization = .denied
        model.refreshPairedDevices()
        XCTAssertEqual(access.state, .denied)
        XCTAssertEqual(model.connectionState, .idle)
        XCTAssertEqual(losses, 1)
        XCTAssertEqual(transitions, [true, false])
        let pausedGeneration = model.selection.generation
        model.refreshPairedDevices()
        XCTAssertEqual(model.selection.generation, pausedGeneration)
        XCTAssertEqual(losses, 1)
        let pausedReads = reads
        authorization = .allowed
        access.refresh()
        XCTAssertEqual(access.state, .allowed)
        XCTAssertGreaterThan(reads, pausedReads)
        XCTAssertEqual(model.connectionState, .connecting)
        XCTAssertEqual(transitions, [true, false, true])
        model.releaseConnection()
        await Task.yield()
    }

    func testRaycastRejectsUnresolvedPermissionBeforeConnectionOrFindChecks() async {
        let model = BudsViewModel(defaults: defaults(), bluetoothAllowed: false, discoverDevices: { XCTFail(); return [] })
        for command in [RaycastCommand.noiseCancellation, .ringLeft] {
            do {
                try await model.performRaycastCommand(command, deadline: .distantFuture)
                XCTFail("Expected permission failure")
            } catch { XCTAssertTrue(error.localizedDescription.contains("Bluetooth access is unavailable")) }
        }
        XCTAssertEqual(model.connectionState, .idle)
    }

    func testRaycastWaitingCommandStopsOnRuntimePermissionLoss() async {
        var authorization = BluetoothAuthorization.allowed
        var permissionChecks = 0
        let model = BudsViewModel(defaults: defaults(), authorizationAllowed: {
            permissionChecks += 1
            return authorization == .allowed
        }, discoverDevices: { [] })
        let command = Task { try await model.performRaycastCommand(.noiseCancellation, deadline: .distantFuture) }
        for _ in 0..<100 where permissionChecks < 3 { await Task.yield() }
        XCTAssertGreaterThanOrEqual(permissionChecks, 3, "Command must enter its connection wait before revocation")
        authorization = .denied
        do { try await command.value; XCTFail("Expected permission failure") }
        catch { XCTAssertTrue(error.localizedDescription.contains("Bluetooth access is unavailable")) }
        XCTAssertEqual(model.connectionState, .idle)
    }

    func testDeniedAndRestrictedDoNotRequest() {
        for authorization in [BluetoothAuthorization.denied, .restricted] {
            let access = BluetoothAccess(read: { authorization }, request: { _ in XCTFail("Must not request") })
            access.allow()
            XCTAssertEqual(access.state, authorization == .denied ? .denied : .restricted)
        }
    }

    func testRevocationDuringInventoryReadDoesNotEraseSavedTarget() {
        let name = "BluetoothAccessTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("fixture", forKey: DeviceSelection.defaultsKey)
        var allowed = true
        var reads = 0
        let model = BudsViewModel(defaults: defaults, authorizationAllowed: { allowed }, discoverDevices: {
            reads += 1
            if reads == 1 { return [PairedBuds(id: "fixture", name: "Saved", model: .gen1, connected: false)] }
            allowed = false
            return []
        })
        model.refreshPairedDevices()
        XCTAssertEqual(model.selectedDeviceID, "fixture")
        XCTAssertEqual(defaults.string(forKey: DeviceSelection.defaultsKey), "fixture")
        model.refreshPairedDevices()
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(model.connectionState, .idle)
    }

    func testPermissionPausePreservesSelectionCacheAndDoesNotReadInventory() async {
        let name = "BluetoothAccessTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("fixture", forKey: DeviceSelection.defaultsKey)
        var cached = BudsDisplayState(deviceID: "fixture", deviceName: "Saved headphones", model: .gen1)
        cached.update(left: 42, right: 43, caseLevel: 44, anc: .active)
        cached.save(defaults: defaults)
        var reads = 0
        let model = BudsViewModel(defaults: defaults, bluetoothAllowed: false, discoverDevices: {
            reads += 1
            return [PairedBuds(id: "fixture", name: "Saved headphones", model: .gen1, connected: false)]
        }, sessionAttempt: { _ in XCTFail("Permission must gate session attempts"); return (false, nil) },
        inventory: { XCTFail("Permission must gate inventory"); return [] })
        model.refreshPairedDevices(); model.acquireConnection(); model.connectSelectedDevice()
        await Task.yield()
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(model.selectedDeviceID, "fixture")
        XCTAssertEqual(model.lastKnown?.leftBattery, 42)
        XCTAssertEqual(model.connectionState, .idle)
        model.setBluetoothAllowed(true)
        XCTAssertGreaterThan(reads, 0)
        model.setBluetoothAllowed(false)
        let priorReads = reads
        model.refreshPairedDevices(); model.connectSelectedDevice()
        await Task.yield()
        XCTAssertEqual(reads, priorReads)
        XCTAssertEqual(defaults.string(forKey: DeviceSelection.defaultsKey), "fixture")
        XCTAssertEqual(model.lastKnown?.leftBattery, 42)
        XCTAssertEqual(model.connectionState, .idle)
        model.releaseConnection()
    }
}
