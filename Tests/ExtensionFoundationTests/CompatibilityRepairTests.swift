import XCTest
import CryptoKit
import HeadphoneCore
import ExtensionRuntime

final class CompatibilityRepairTests: XCTestCase {
    func testLegacyMinimalProfileDefaultsOnlyOptionalCollections() throws {
        let json = #"{"id":"legacy","manufacturer":"Fixture","name":"Legacy","verification":"untested","components":[],"features":[{"id":"common.mono","name":"Mono","verification":"experimental","access":"writeOnly","editor":"toggle"}]}"#
        let profile = try JSONDecoder().decode(ModelProfile.self, from: Data(json.utf8))
        XCTAssertTrue(profile.inputs.isEmpty)
        let feature = try XCTUnwrap(profile.features.first)
        XCTAssertTrue(feature.choices.isEmpty && feature.noiseModes.isEmpty && feature.eqBands.isEmpty)
        XCTAssertTrue(feature.gestures.isEmpty && feature.componentIDs.isEmpty && feature.requiresFeatures.isEmpty)
        for unknown in [json.replacingOccurrences(of: "toggle", with: "futureRenderer"),
                        json.replacingOccurrences(of: "experimental", with: "futureSupport") ] {
            XCTAssertThrowsError(try JSONDecoder().decode(ModelProfile.self, from: Data(unknown.utf8)))
        }
    }
    func testCorruptAndRetiredKeyCacheRecoveryRetainsReplayProtection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("catalog.json")
        let oldKey = Curve25519.Signing.PrivateKey(), newKey = Curve25519.Signing.PrivateKey()
        let oldAuth = Ed25519CatalogAuthenticator(trustedKeys: ["old": oldKey.publicKey.rawRepresentation])
        let newAuth = Ed25519CatalogAuthenticator(trustedKeys: ["new": newKey.publicKey.rawRepresentation])
        func signed(_ sequence: UInt64, key: Curve25519.Signing.PrivateKey, id: String) throws -> SignedCatalog {
            let payload = try JSONEncoder().encode(ExtensionCatalog(sequence: sequence, expiresAt: Date().addingTimeInterval(3600), releases: []))
            return SignedCatalog(keyID: id, payload: payload, signature: try key.signature(for: payload))
        }
        let original = try signed(10, key: oldKey, id: "old")
        _ = try await CatalogStore(cacheURL: url, source: RepairSource(document: original), authenticator: oldAuth).refresh()
        let rotated = try signed(11, key: newKey, id: "new")
        _ = try await CatalogStore(cacheURL: url, source: RepairSource(document: rotated), authenticator: newAuth).refresh()
        try Data("broken cache".utf8).write(to: url)
        let recovery = try signed(12, key: newKey, id: "new")
        let restored = try await CatalogStore(cacheURL: url, source: RepairSource(document: recovery), authenticator: newAuth).refresh()
        XCTAssertEqual(restored.catalog.sequence, 12)
        // Restoring an older, correctly signed cache must not reset the accepted sequence.
        try JSONEncoder().encode(rotated).write(to: url)
        do {
            _ = try await CatalogStore(cacheURL: url, source: RepairSource(document: rotated), authenticator: newAuth).refresh()
            XCTFail("Replay accepted after cache replacement")
        } catch { XCTAssertEqual(error as? InstallationError, .downgradeDenied) }
        try Data("broken again".utf8).write(to: url)
        let changedSameSequence = try signed(12, key: newKey, id: "new")
        do {
            _ = try await CatalogStore(cacheURL: url, source: RepairSource(document: changedSameSequence), authenticator: newAuth).refresh()
            XCTFail("Changed same-sequence payload accepted")
        } catch { XCTAssertEqual(error as? InstallationError, .signatureRejected) }
    }
}
private struct RepairSource: CatalogSource {
    let document: SignedCatalog
    func fetch() async throws -> SignedCatalog { document }
}
