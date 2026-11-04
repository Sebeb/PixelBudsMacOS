import Foundation
import ManufacturerSDK
import GalaxyBudsProvider

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--emit-resources"), arguments.indices.contains(index + 1) {
    let directory = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try encoder.encode(Catalog.manifest).write(to: directory.appendingPathComponent("extension-manifest.json"))
    try encoder.encode(SupportMatrix.current).write(to: directory.appendingPathComponent("support-matrix.json"))
    exit(0)
}
do {
    try await ExtensionServer.run(manifest: Catalog.manifest, provider: GalaxyBudsProvider())
} catch {
    FileHandle.standardError.write(Data("GalaxyBudsExtension is launched by its host app (\(error)).\n".utf8))
    exit(64)
}
