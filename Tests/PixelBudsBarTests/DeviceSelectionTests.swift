import XCTest
import GoogleProvider
import HeadphoneCore
@testable import PixelBudsBar

@MainActor
final class DeviceSelectionTests: XCTestCase {
    private let a = PairedBuds(id: "fixture-A", name: "Personal A", model: .gen1, connected: false)
    private let b = PairedBuds(id: "fixture-B", name: "Personal B", model: .gen2, connected: true)

    private func defaults() -> UserDefaults {
        let name = "DeviceSelectionTests.\(UUID())"
        let value = UserDefaults(suiteName: name)!
        addTeardownBlock { value.removePersistentDomain(forName: name) }
        return value
    }

    func testInitialChoicePrefersConnectedButHonorsSavedDisconnectedTarget() {
        XCTAssertEqual(DeviceSelection(devices: [a, b], savedID: nil).deviceID, b.id)
        XCTAssertEqual(DeviceSelection(devices: [a, b], savedID: a.id).deviceID, a.id)
        XCTAssertEqual(DeviceSelection(devices: [a, b], savedID: "unpaired").deviceID, b.id)
        XCTAssertNil(DeviceSelection(devices: [], savedID: a.id).deviceID)
    }

    func testReturnToSameDeviceDoesNotAcceptOriginalWork() {
        var selection = DeviceSelection(devices: [a, b], savedID: a.id)
        let originalChoice = selection.choiceToken
        let original = selection.generation
        selection.select(b.id)
        let second = selection.generation
        selection.select(a.id)
        XCTAssertEqual(selection.deviceID, a.id)
        XCTAssertFalse(selection.acceptsChoice(originalChoice))
        XCTAssertFalse(selection.accepts(original))
        XCTAssertFalse(selection.accepts(second))
        XCTAssertTrue(selection.accepts(selection.generation))
    }

    func testSwitchLoadsOnlySelectedCacheAndPersistsTarget() {
        let store = defaults()
        var cachedA = BudsDisplayState(deviceID: a.id, deviceName: a.name, model: a.model)
        cachedA.update(left: 13, right: 14, caseLevel: 15, anc: .active)
        cachedA.save(defaults: store)
        store.set(a.id, forKey: DeviceSelection.defaultsKey)
        let devices = [a, b]
        let model = BudsViewModel(defaults: store, discoverDevices: { devices })
        XCTAssertEqual(model.lastKnown?.leftBattery, 13)
        model.selectDevice(b.id)
        XCTAssertNil(model.snapshot)
        XCTAssertEqual(model.lastKnown?.deviceID, b.id)
        XCTAssertEqual(model.lastKnown?.deviceName, b.name)
        XCTAssertNil(model.lastKnown?.leftBattery)
        XCTAssertEqual(store.string(forKey: DeviceSelection.defaultsKey), b.id)
        model.selectDevice(a.id)
        XCTAssertEqual(model.lastKnown?.leftBattery, 13)
        XCTAssertEqual(BudsViewModel(defaults: store, discoverDevices: { devices }).selectedDeviceID, a.id)
    }

    func testUnchangedConnectionsDoNotOverrideManualSelection() {
        let store = defaults()
        store.set(a.id, forKey: DeviceSelection.defaultsKey)
        let devices = [a, b]
        let model = BudsViewModel(defaults: store, discoverDevices: { devices })
        model.refreshPairedDevices()
        XCTAssertEqual(model.selectedDeviceID, a.id)
        model.selectDevice("not paired")
        XCTAssertEqual(model.selectedDeviceID, a.id)
    }

    func testNewConnectionSelectsDeviceAndInvalidatesPreviousChoice() {
        let store = defaults()
        store.set(a.id, forKey: DeviceSelection.defaultsKey)
        var devices = [a, PairedBuds(id: b.id, name: b.name, model: b.model, connected: false)]
        var cached = BudsDisplayState(deviceID: b.id, deviceName: b.name, model: b.model)
        cached.update(left: 78, right: 79, caseLevel: 80, anc: .active)
        cached.save(defaults: store)
        let model = BudsViewModel(defaults: store, discoverDevices: { devices })
        let oldChoice = model.selection.choiceToken
        let oldGeneration = model.selection.generation
        devices = [a, b]
        model.refreshPairedDevices()
        XCTAssertEqual(model.selectedDeviceID, b.id)
        XCTAssertEqual(model.lastKnown?.deviceID, b.id)
        XCTAssertEqual(model.lastKnown?.leftBattery, 78)
        XCTAssertEqual(store.string(forKey: DeviceSelection.defaultsKey), b.id)
        XCTAssertFalse(model.selection.acceptsChoice(oldChoice))
        XCTAssertFalse(model.selection.accepts(oldGeneration))
        XCTAssertNil(model.snapshot)

        model.selectDevice(a.id)
        model.refreshPairedDevices()
        XCTAssertEqual(model.selectedDeviceID, a.id)
        devices = [a, PairedBuds(id: b.id, name: b.name, model: b.model, connected: false)]
        model.refreshPairedDevices()
        XCTAssertEqual(model.selectedDeviceID, a.id)
        devices = [a, b]
        model.refreshPairedDevices()
        XCTAssertEqual(model.selectedDeviceID, b.id)
    }

    func testConnectionNotificationSelectsItsDeviceAfterPollingCoalescedEdges() {
        let store = defaults()
        let c = PairedBuds(id: "fixture-C", name: "Personal C", model: .gen1, connected: true)
        var devices = [a]
        let model = BudsViewModel(defaults: store, discoverDevices: { devices })
        devices = [a, b, c]
        model.refreshPairedDevices()
        XCTAssertEqual(model.selectedDeviceID, b.id)
        model.deviceDidConnect(c.id)
        XCTAssertEqual(model.selectedDeviceID, c.id)
        model.selectDevice(b.id)
        model.refreshPairedDevices()
        XCTAssertEqual(model.selectedDeviceID, b.id)
    }

    func testUnsupportedNativeConnectionDoesNotSwitchSelection() {
        let store = defaults()
        let profile = ModelProfile(id: "fixture.model", manufacturer: "Fixture", name: "Headphones",
            verification: .untested, components: [], features: [])
        let manifest = ExtensionManifest(id: "fixture.provider", publisherID: "fixture", name: "Fixture",
            version: .init(1, 0, 0), executable: "Fixture", models: [profile],
            matchingRules: [.init(modelID: profile.id, manufacturerID: "fixture")])
        let provider = InstalledProvider(manifest: manifest, executableURL: URL(fileURLWithPath: "/unused"), resourcesURL: URL(fileURLWithPath: "/unused"))
        var devices = [a]
        let model = BudsViewModel(defaults: store, waitForProviders: true, discoverDevices: { devices }, inventory: {
            [.init(id: self.a.id, name: self.a.name, manufacturerID: "fixture"),
             .init(id: "unsupported", name: "Other device", manufacturerID: "other")]
        })
        model.replaceProviders([provider])
        devices.append(.init(id: "unsupported", name: "Other device", model: .unknown, connected: true))
        model.deviceDidConnect("unsupported")
        XCTAssertEqual(model.selectedDeviceID, a.id)
        XCTAssertEqual(model.pairedDevices.map(\.id), [a.id])
    }

    func testPendingRaycastCommandIsRejectedAfterQuickABASelection() async {
        let store = defaults()
        store.set(a.id, forKey: DeviceSelection.defaultsKey)
        let devices = [a, b]
        let model = BudsViewModel(defaults: store, discoverDevices: { devices })
        var commandStarted = false
        let command = Task {
            commandStarted = true
            try await model.performRaycastCommand(.noiseCancellation, deadline: Date().addingTimeInterval(2))
        }
        while !commandStarted { await Task.yield() }
        model.selectDevice(b.id)
        model.selectDevice(a.id)
        do {
            try await command.value
            XCTFail("A pending command must not follow the user to another session")
        } catch {
            XCTAssertTrue(String(describing: error).contains("changed"))
        }
        XCTAssertNil(model.snapshot)
        XCTAssertNil(model.lastWriteError)
    }

    func testPendingRaycastCommandSurvivesReconnectOfSameSelection() async {
        let store = defaults()
        store.set(a.id, forKey: DeviceSelection.defaultsKey)
        let devices = [a, b]
        let model = BudsViewModel(defaults: store, discoverDevices: { devices })
        var commandStarted = false
        let command = Task {
            commandStarted = true
            try await model.performRaycastCommand(.noiseCancellation, deadline: Date().addingTimeInterval(0.25))
        }
        while !commandStarted { await Task.yield() }
        let sessionToken = model.selection.generation
        let choiceToken = model.selection.choiceToken
        model.forceReconnect()
        XCTAssertFalse(model.selection.accepts(sessionToken))
        XCTAssertTrue(model.selection.acceptsChoice(choiceToken))
        do {
            try await command.value
            XCTFail("Fixture addresses cannot connect")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("did not connect in time"))
        }
        XCTAssertEqual(model.selectedDeviceID, a.id)
    }

    func testRemovedSelectionFallsBackToRemainingPair() {
        let store = defaults()
        store.set(a.id, forKey: DeviceSelection.defaultsKey)
        var devices = [a, b]
        let model = BudsViewModel(defaults: store, discoverDevices: { devices })
        let oldChoice = model.selection.choiceToken
        devices = [b]
        model.refreshPairedDevices()
        XCTAssertEqual(model.selectedDeviceID, b.id)
        XCTAssertEqual(model.lastKnown?.deviceID, b.id)
        XCTAssertEqual(store.string(forKey: DeviceSelection.defaultsKey), b.id)
        XCTAssertFalse(model.selection.acceptsChoice(oldChoice))
    }

    func testProviderDisableAndRecoveryRetainTheExplicitPairedChoice() {
        let store = defaults()
        store.set(a.id, forKey: DeviceSelection.defaultsKey)
        let identities = [DeviceIdentity(id: a.id, name: a.name, manufacturerID: "fixture", productID: "1"),
                          DeviceIdentity(id: b.id, name: b.name, manufacturerID: "fixture", productID: "2")]
        let providers = identities.enumerated().map { index, identity in
            let profile = ModelProfile(id: "fixture.model\(index)", manufacturer: "Fixture", name: identity.name,
                verification: .untested, components: [], features: [])
            let manifest = ExtensionManifest(id: "fixture.provider\(index)", publisherID: "fixture", name: "Fixture",
                version: .init(1, 0, 0), executable: "Fixture", models: [profile],
                matchingRules: [.init(modelID: profile.id, manufacturerID: "fixture", productID: identity.productID)])
            return InstalledProvider(manifest: manifest, executableURL: URL(fileURLWithPath: "/unused"), resourcesURL: URL(fileURLWithPath: "/unused"))
        }
        let devices = [a, b]
        let model = BudsViewModel(defaults: store, waitForProviders: true, discoverDevices: { devices }, inventory: { identities })
        XCTAssertTrue(model.pairedDevices.isEmpty)
        model.replaceProviders(providers)
        XCTAssertEqual(model.selectedDeviceID, a.id)
        model.replaceProviders([providers[1]])
        XCTAssertEqual(model.selectedDeviceID, b.id)
        XCTAssertEqual(store.string(forKey: DeviceSelection.defaultsKey), a.id)
        model.replaceProviders([])
        XCTAssertNil(model.selectedDeviceID)
        XCTAssertEqual(store.string(forKey: DeviceSelection.defaultsKey), a.id)
        model.replaceProviders(providers)
        XCTAssertEqual(model.selectedDeviceID, a.id)
        model.selectDevice(b.id)
        model.replaceProviders([providers[0]])
        model.replaceProviders(providers)
        XCTAssertEqual(model.selectedDeviceID, b.id)
    }

    func testRemovingAllPairsClearsTargetAndFuturePairingIsSelected() {
        let store = defaults()
        store.set(a.id, forKey: DeviceSelection.defaultsKey)
        var devices = [a]
        let model = BudsViewModel(defaults: store, discoverDevices: { devices })
        model.acquireConnection()
        devices = []
        model.refreshPairedDevices()
        XCTAssertNil(model.selectedDeviceID)
        XCTAssertNil(model.lastKnown)
        XCTAssertNil(model.snapshot)
        XCTAssertNil(store.string(forKey: DeviceSelection.defaultsKey))
        XCTAssertEqual(model.connectionState, .idle)
        devices = [b]
        model.refreshPairedDevices()
        XCTAssertEqual(model.selectedDeviceID, b.id)
        XCTAssertEqual(model.lastKnown?.deviceID, b.id)
        XCTAssertEqual(model.connectionState, .connecting)
        model.releaseConnection()
    }

    func testRefreshOwnershipCanRestartAfterTeardownWithoutOldCompletionClearingIt() throws {
        var refresh = PopoverRefreshOwnership()
        let old = try XCTUnwrap(refresh.begin())
        XCTAssertNil(refresh.begin())
        refresh.reset()
        let replacement = try XCTUnwrap(refresh.begin())
        refresh.finish(old)
        XCTAssertEqual(refresh.owner, replacement)
        refresh.finish(replacement)
        XCTAssertNotNil(refresh.begin())
    }

    func testProductIDIdentifiesModelWithoutPersonalName() {
        XCTAssertEqual(providerModel(productID: 0x3004).displayName, "Pixel Buds Pro")
        XCTAssertEqual(providerModel(productID: 0x3005).displayName, "Pixel Buds Pro 2")
        XCTAssertEqual(providerModel(productID: nil), .unknown)
        XCTAssertEqual(providerModel(productID: 0xffff), .unknown)
    }
}

private func providerModel(productID: Int?) -> PresentationModel {
    guard let productID else { return .unknown }
    let identity = DeviceIdentity(id: "fixture", name: "Personal name", manufacturerID: "00e0", productID: String(format: "%04x", productID))
    guard let rule = GoogleProfiles.manifest.matchingRules.first(where: { $0.matches(identity) }),
          let profile = GoogleProfiles.manifest.models.first(where: { $0.id == rule.modelID }) else { return .unknown }
    return PresentationModel(profile: profile)
}
