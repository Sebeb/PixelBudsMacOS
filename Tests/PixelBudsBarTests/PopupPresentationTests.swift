import XCTest
import SwiftUI
import HeadphoneCore
import GoogleProvider
@testable import PixelBudsBar

@MainActor
final class PopupPresentationTests: XCTestCase {
    private func snapshot() -> BudsViewModel.BudsSnapshot {
        BudsViewModel.BudsSnapshot(
            model: .gen2, leftBatteryKnown: true, rightBatteryKnown: true,
            updatedAt: Date(), leftBattery: 0, leftCharging: true,
            rightBattery: 70, rightCharging: true, caseBattery: 80,
            caseChargingKnown: true, caseCharging: false, leftInCase: true,
            rightInCase: true, anc: .unknown, deviceName: "Pixel Buds Pro 2",
            supportsAdaptiveAnc: true)
    }

    private func history() -> BudsDisplayState {
        var value = BudsDisplayState(deviceID: "fixture", deviceName: "My Buds", model: .gen2)
        value.update(left: 12, right: 70, caseLevel: 80, anc: .aware)
        return value
    }

    func testConnectingKeepsHistoryNoncurrentAndControlsDisabled() {
        for nativeConnected in [false, true] {
            let value = PopupPresentation(snapshot: nil, retained: history(), connection: .connecting,
                                          nativeConnected: nativeConnected)
            XCTAssertEqual(value.statusLabel, nativeConnected ? "Updating" : "Connecting…")
            XCTAssertEqual(value.updating, nativeConnected)
            XCTAssertEqual(value.components.map(\.percent), [12, 80, 70])
            XCTAssertTrue(value.components.allSatisfy {
                $0.status == (nativeConnected ? .updating : .disconnected) && !$0.available
            })
            XCTAssertFalse(value.connected)
            XCTAssertFalse(value.ancEnabled)
            XCTAssertFalse(value.canRing)
        }
    }

    func testBluetoothConnectedDuringControlRecoveryNeverLooksDisconnected() {
        for state: BudsViewModel.ConnectionState in [.idle, .connecting, .error("Control unavailable")] {
            let presentation = PopupPresentation(snapshot: nil, retained: history(), connection: state,
                                                 nativeConnected: true)
            XCTAssertEqual(presentation.statusLabel, "Updating")
            XCTAssertTrue(presentation.updating)
            XCTAssertTrue(presentation.components.allSatisfy { $0.status == .updating })
            XCTAssertFalse(presentation.connected)
            XCTAssertFalse(presentation.ancEnabled)
            XCTAssertFalse(presentation.canRing)
            XCTAssertFalse(StatusDisplay.shouldHide(enabled: true, connection: state, nativeConnected: true))
        }
    }

    func testRenderSwitchingFixturesWhenRequested() throws {
        guard let directory = ProcessInfo.processInfo.environment["POPUP_FIXTURE_DIRECTORY"] else { return }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        for nativeConnected in [false, true] {
            let presentation = PopupPresentation(snapshot: nil, retained: history(), connection: .connecting,
                                                 nativeConnected: nativeConnected)
            for dark in [false, true] {
                let renderer = ImageRenderer(content: PopupContentView(presentation: presentation)
                    .background(dark ? Color.black : Color.white)
                    .environment(\.colorScheme, dark ? .dark : .light))
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.cgImage)
                let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                let name = "\(nativeConnected ? "syncing" : "connecting")-\(dark ? "dark" : "light").png"
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
            }
        }
    }

    func testRefreshDuringHydrationRetriesEarlierMissingFieldOnce() async {
        final class Session {}
        let session = Session()
        let coordinator = SettingsRefreshCoordinator<Session>()
        var live = snapshot()
        var reads = 0
        var passes = 0
        await coordinator.refresh(session: session, isCurrent: { true }) {
            passes += 1
            await SnapshotHydration.fillMissing(\.multipoint, read: {
                reads += 1
                if reads == 1 { throw CancellationError() }
                return true
            }, current: { live }, publish: { live = $0 })
            if passes == 1 {
                // Undocking before this pass finishes must retry the earlier failure.
                for _ in 0..<3 {
                    await coordinator.refresh(session: session, isCurrent: { true }) {
                        XCTFail("Overlapping refresh")
                    }
                }
            }
        }
        XCTAssertEqual(passes, 2)
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(live.multipoint, true)
    }

    func testQueuedRefreshIsDiscardedWhenSessionChanges() async {
        final class Session {}
        let session = Session()
        let replacement = Session()
        let coordinator = SettingsRefreshCoordinator<Session>()
        var current = session
        var passes = 0
        await coordinator.refresh(session: session, isCurrent: { current === session }) {
            passes += 1
            await coordinator.refresh(session: session, isCurrent: { true }) {
                XCTFail("Overlapping refresh")
            }
            current = replacement
            await coordinator.refresh(session: replacement, isCurrent: { current === replacement }) {
                passes += 1
            }
        }
        XCTAssertEqual(passes, 2)
    }

    func testQueuedRefreshIsDiscardedOnCancellation() async {
        final class Session {}
        let session = Session()
        let coordinator = SettingsRefreshCoordinator<Session>()
        var passes = 0
        let task = Task {
            await coordinator.refresh(session: session, isCurrent: { true }) {
                passes += 1
                await coordinator.refresh(session: session, isCurrent: { true }) {
                    XCTFail("Overlapping refresh")
                }
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await task.value
        XCTAssertEqual(passes, 1)
    }

    func testBlockedOptionalReadLeavesRuntimeVisibleAndPreservesNewerValue() async {
        var live = snapshot()
        live.leftInCase = false
        let reading = expectation(description: "optional read started")
        var resume: CheckedContinuation<Bool, Never>?
        let task = Task {
            await SnapshotHydration.fillMissing(\.multipoint, read: {
                await withCheckedContinuation { continuation in
                    resume = continuation
                    reading.fulfill()
                }
            }, current: { live }, publish: { live = $0 })
        }
        await fulfillment(of: [reading], timeout: 1)
        let presentation = PopupPresentation(snapshot: live, retained: nil, connection: .connected)
        XCTAssertEqual(presentation.components[0].percent, 0)
        XCTAssertTrue(presentation.connected)
        XCTAssertNil(live.multipoint)
        live.multipoint = false
        resume?.resume(returning: true)
        await task.value
        XCTAssertEqual(live.multipoint, false)
    }

    func testOptionalReadCannotPublishIntoReplacementSession() async {
        let live = snapshot()
        var current: BudsViewModel.BudsSnapshot? = live
        var publications = 0
        await SnapshotHydration.fillMissing(\.multipoint, read: {
            current = nil
            return true
        }, current: { current }, publish: { _ in publications += 1 })
        XCTAssertEqual(publications, 0)
    }

    func testOptionalReadHydratesMissingFieldAndPreservesRuntime() async {
        var live = snapshot()
        await SnapshotHydration.fillMissing(\.multipoint, read: { true },
                                            current: { live }, publish: { live = $0 })
        XCTAssertEqual(live.multipoint, true)
        XCTAssertEqual(live.rightBattery, 70)
        XCTAssertTrue(live.leftBatteryKnown)
    }

    func testCancelledOptionalReadCannotPublish() async {
        var live = snapshot()
        let reading = expectation(description: "optional read started")
        var resume: CheckedContinuation<Bool, Never>?
        var publications = 0
        let task = Task {
            await SnapshotHydration.fillMissing(\.multipoint, read: {
                await withCheckedContinuation { continuation in
                    resume = continuation
                    reading.fulfill()
                }
            }, current: { live }, publish: { live = $0; publications += 1 })
        }
        await fulfillment(of: [reading], timeout: 1)
        task.cancel()
        resume?.resume(returning: true)
        await task.value
        XCTAssertNil(live.multipoint)
        XCTAssertEqual(publications, 0)
    }

    func testDisconnectedRetainsLevelsAndSelectionWithoutCurrentStatus() {
        var stale = snapshot()
        stale.activeCodec = "AAC"
        stale.canRingBuds = true
        let value = PopupPresentation(snapshot: stale, retained: history(), connection: .idle)
        XCTAssertEqual(value.components.map(\.percent), [12, 80, 70])
        XCTAssertTrue(value.components.allSatisfy { !$0.available && $0.status == .disconnected })
        XCTAssertEqual(value.selectedAnc, .aware)
        XCTAssertFalse(value.ancEnabled)
        XCTAssertNil(value.codec)
        XCTAssertFalse(value.canRing)
        XCTAssertEqual(value.deviceName, "My Buds")
    }

    func testUnknownDoesNotInventZeroOrAdaptiveSupport() {
        let value = PopupPresentation(snapshot: nil, retained: nil, connection: .idle)
        XCTAssertTrue(value.components.allSatisfy { $0.percent == nil && $0.batteryLabel == "\u{2014}" })
        XCTAssertNil(value.selectedAnc)
        XCTAssertEqual(value.modes, [.off, .active, .aware])
        XCTAssertEqual(value.components.map(\.assetName),
                       ["Unknown-Left", "Unknown-Case", "Unknown-Right"])
    }

    func testChargingAndUnavailableComponentUseLiveKnowledge() {
        var live = snapshot()
        live.rightBatteryKnown = false
        live.activeCodec = "AAC"
        let value = PopupPresentation(snapshot: live, retained: history(), connection: .connected)
        XCTAssertEqual(value.components[0].status, .chargingInCase)
        XCTAssertEqual(value.components[0].batteryLabel, "0%")
        XCTAssertEqual(value.components[1].status, .connected)
        XCTAssertEqual(value.components[2].status, .disconnected)
        XCTAssertEqual(value.components[2].percent, 70)
        XCTAssertEqual(value.codec, "AAC")
        XCTAssertEqual(value.selectedAnc, .aware)
        XCTAssertTrue(value.ancEnabled)
        XCTAssertTrue(value.modes.contains(.adaptive))
    }

    func testLiveKnownAncOverridesHistoryAndEnablesControl() {
        var live = snapshot()
        live.leftInCase = false
        live.anc = .active
        let value = PopupPresentation(snapshot: live, retained: history(), connection: .connected)
        XCTAssertEqual(value.selectedAnc, .active)
        XCTAssertTrue(value.ancEnabled)
    }

    func testDockedBudsWithUnknownModeCanQueueChoiceWithoutChangingTelemetry() {
        let live = snapshot()
        let value = PopupPresentation(snapshot: live, retained: history(), connection: .connected,
                                      pendingAnc: .adaptive)
        XCTAssertTrue(value.ancEnabled)
        XCTAssertEqual(value.selectedAnc, .adaptive)
        XCTAssertEqual(live.anc, .unknown)
        let disconnected = PopupPresentation(snapshot: live, retained: history(), connection: .idle,
                                             pendingAnc: .adaptive)
        XCTAssertFalse(disconnected.ancEnabled)
        XCTAssertEqual(disconnected.selectedAnc, .aware)
    }

    func testRingingRequiresCurrentConnectionAndConfirmedDeviceState() {
        var live = snapshot()
        live.canRingBuds = true
        XCTAssertFalse(PopupPresentation(snapshot: live, retained: nil, connection: .connected).isRinging)
        live.ringingComponents = 2
        XCTAssertTrue(PopupPresentation(snapshot: live, retained: nil, connection: .connected).isRinging)
        XCTAssertFalse(PopupPresentation(snapshot: live, retained: nil, connection: .idle).isRinging)
        live.canRingBuds = false
        XCTAssertFalse(PopupPresentation(snapshot: live, retained: nil, connection: .connected).isRinging)
    }

    func testOfficialPhotosUseProviderVariantsWithoutChangingTelemetry() {
        for profile in GoogleProfiles.manifest.models {
            for variant in profile.artworkVariants {
                var live = snapshot()
                live.resourcesURL = providerResources
                live.neutral = DeviceSnapshot(context: SessionContext(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture"),
                    profile: profile, revision: 1,
                    components: [.init(id: "left", batteryPercent: 0), .init(id: "case", batteryPercent: 80), .init(id: "right", batteryPercent: 70)], artworkVariantID: variant.id)
                let value = PopupPresentation(snapshot: live, retained: nil, connection: .connected)
                XCTAssertEqual(value.components.map(\.kind), [.left, .caseUnit, .right])
                XCTAssertEqual(value.components.map(\.percent), [0,80,70])
                for component in value.components {
                    if component.assetName.hasSuffix(".png") {
                        XCTAssertEqual(component.image.representations.first?.pixelsWide, 512)
                        XCTAssertEqual(component.image.representations.first?.pixelsHigh, 512)
                    } else { XCTAssertTrue(component.image.isValid) }
                }
            }
        }
    }
    private var providerResources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/GoogleProvider/Resources")
    }

    // Opt-in rendering provides fixtures without constructing a Bluetooth view model.
    func testRenderFixturesWhenRequested() throws {
        guard let directory = ProcessInfo.processInfo.environment["POPUP_FIXTURE_DIRECTORY"] else { return }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        var partial = snapshot()
        partial.rightBatteryKnown = false
        var ringing = snapshot()
        ringing.canRingBuds = true
        ringing.ringingComponents = 2
        var ready = snapshot()
        ready.canRingBuds = true
        var fixtures: [(String, PopupPresentation)] = [
            ("ringing", PopupPresentation(snapshot: ringing, retained: nil, connection: .connected)),
            ("ring-ready", PopupPresentation(snapshot: ready, retained: nil, connection: .connected)),
            ("updating", PopupPresentation(snapshot: nil, retained: history(), connection: .connecting, nativeConnected: true)),
            ("disconnected", PopupPresentation(snapshot: nil, retained: history(), connection: .idle)),
            ("charging", PopupPresentation(snapshot: snapshot(), retained: history(), connection: .connected)),
            ("one-unknown", PopupPresentation(snapshot: partial, retained: nil, connection: .connected)),
            ("unknown", PopupPresentation(snapshot: nil, retained: nil, connection: .idle))
        ]
        for profile in GoogleProfiles.manifest.models {
            for variant in profile.artworkVariants {
                var live = snapshot()
                live.deviceName = profile.name + " " + variant.name
                live.resourcesURL = providerResources
                live.neutral = DeviceSnapshot(context: .init(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture"),
                    profile: profile, revision: 1, components: [.init(id: "left", batteryPercent: 70), .init(id: "right", batteryPercent: 80)], artworkVariantID: variant.id)
                fixtures.append(("artwork-\(variant.id)", PopupPresentation(snapshot: live, retained: nil, connection: .connected)))
            }
        }
        for (name, presentation) in fixtures {
            for dark in [false, true] {
                let renderer = ImageRenderer(content: PopupContentView(presentation: presentation)
                    .background(dark ? Color.black : Color.white)
                    .environment(\.colorScheme, dark ? .dark : .light))
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.cgImage)
                let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
            }
        }
    }
}
