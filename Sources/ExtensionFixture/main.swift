import Foundation
import HeadphoneCore
import ExtensionProtocol
import ManufacturerSDK

let profile = ModelProfile(id: "fixture.headset", manufacturer: "Fixture", name: "Test Headset",
    verification: .untested, components: [.init(id: "headset", role: .headset, name: "Headset")], features: [])
let manifest = ExtensionManifest(id: "org.example.fixture", publisherID: "fixture", name: "Fixture",
    version: .init(1, 0, 0), transportServices: ["fixture.service"], executable: "Fixture", models: [profile])

struct FixtureProvider: ManufacturerProvider {
    func open(_ request: OpenSession, client: ExtensionClient) async throws -> DeviceSnapshot {
        if request.device.id == "broker" { _ = try await client.openTransport(serviceID: "fixture.service") }
        return DeviceSnapshot(context: request.context, profile: profile, revision: 1,
                       components: [.init(id: "headset", batteryPercent: 0)])
    }
    func command(_ operation: DeviceOperation, context: SessionContext) async throws -> CommandResult {
        if case .refresh(let ids) = operation {
            if ids.contains("crash") { exit(17) }
            if ids.contains("hang") { try await Task.sleep(nanoseconds: 60_000_000_000) }
        }
        return .init(status: .confirmed)
    }
    func close(_ context: SessionContext) async {
        if context.deviceID == "slow-close" { try? await Task.sleep(nanoseconds: 60_000_000_000) }
    }
}
try await ExtensionServer.run(manifest: manifest, provider: FixtureProvider())
