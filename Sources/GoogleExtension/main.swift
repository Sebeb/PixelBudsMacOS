import Foundation
import GoogleProvider
import ManufacturerSDK

@main
struct GoogleExtensionMain {
    static func main() async throws {
        if CommandLine.arguments.contains("--manifest") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            FileHandle.standardOutput.write(try encoder.encode(GoogleProfiles.manifest))
            return
        }
        try await ExtensionServer.run(manifest: GoogleProfiles.manifest, provider: GoogleProvider())
    }
}
