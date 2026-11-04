import XCTest
import HeadphoneCore
import ExtensionRuntime
import GoogleProvider

final class GoogleBundleTests: XCTestCase {
    func testIndependentlyBuiltPackageHasValidatedArtworkAndIdentity() throws {
        guard let directory = ProcessInfo.processInfo.environment["GOOGLE_PACKAGE_DIRECTORY"] else {
            throw XCTSkip("Set GOOGLE_PACKAGE_DIRECTORY after building the independent provider")
        }
        let bundle = try BundleValidator.validate(URL(fileURLWithPath: directory), compatibility:
            .init(version: .init(1,0,0), osVersion: .init(14,0,0), architecture: "arm64"))
        XCTAssertEqual(bundle.manifest, GoogleProfiles.manifest)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: bundle.executableURL.path))
        XCTAssertTrue(bundle.manifest.models.allSatisfy { !$0.artworkVariants.isEmpty })
    }
}
