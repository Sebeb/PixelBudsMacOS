import XCTest
import HeadphoneCore
import ExtensionRuntime

final class ArtworkVariantTests: XCTestCase {
    func testLegacyProfilesDecodeWithoutVariantsAndSnapshotsWithoutIdentity() throws {
        let manifest = fixtureManifest()
        let profile = manifest.models[0]
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? [String: Any])
        object.removeValue(forKey: "artworkVariants")
        let decoded = try JSONDecoder().decode(ModelProfile.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded.artworkVariants, [])
        let context = SessionContext(instanceID: UUID(), sessionID: UUID(), deviceID: "fixture")
        let snapshot = DeviceSnapshot(context: context, profile: decoded, revision: 1)
        let roundtrip = try JSONDecoder().decode(DeviceSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertNil(roundtrip.artworkVariantID)
    }
    func testVariantValidationRejectsDuplicateIDsUnknownComponentsAndEscapingArt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundle = directory.appendingPathComponent("Fixture.app")
        let resources = bundle.appendingPathComponent("Contents/Resources")
        let macOS = bundle.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        var manifest = fixtureManifest()
        let executable = macOS.appendingPathComponent(manifest.executable)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let info = ["CFBundleIdentifier": manifest.id, "CFBundleExecutable": manifest.executable, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        manifest.models[0].components = [.init(id: "headset", role: .headset, name: "Headset")]
        let art = ArtworkReference(path: "picture.svg", accessibilityLabel: "Headset")
        try Data("<svg/>".utf8).write(to: resources.appendingPathComponent("picture.svg"))
        let valid = ArtworkVariant(id: "blue", name: "Blue", components: [.init(id: "headset", popupArtwork: art)])
        let compatibility = HostCompatibility(version: .init(1,0,0), osVersion: .init(14,0,0), architecture: "arm64")
        func save(_ variants: [ArtworkVariant]) throws {
            manifest.models[0].artworkVariants = variants
            try JSONEncoder().encode(manifest).write(to: bundle.appendingPathComponent(BundleValidator.manifestPath))
        }
        try save([valid])
        XCTAssertEqual(try BundleValidator.validate(bundle, compatibility: compatibility).manifest.models[0].artworkVariants, [valid])
        try save([valid, valid])
        XCTAssertThrowsError(try BundleValidator.validate(bundle, compatibility: compatibility))
        var unknown = valid; unknown.components[0].id = "other"
        try save([unknown])
        XCTAssertThrowsError(try BundleValidator.validate(bundle, compatibility: compatibility))
        var duplicate = valid; duplicate.components.append(duplicate.components[0])
        try save([duplicate])
        XCTAssertThrowsError(try BundleValidator.validate(bundle, compatibility: compatibility))
        var escape = valid; escape.components[0].popupArtwork?.path = "../outside.svg"
        try save([escape])
        XCTAssertThrowsError(try BundleValidator.validate(bundle, compatibility: compatibility))
        var missing = valid; missing.menuBarArtwork = .init(path: "missing.svg", accessibilityLabel: "Missing")
        try save([missing])
        XCTAssertThrowsError(try BundleValidator.validate(bundle, compatibility: compatibility))
    }
}
