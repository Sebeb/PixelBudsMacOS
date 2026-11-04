import Foundation

struct RaycastInstaller {
    static func importURL(directory: URL) throws -> URL {
        let context = try JSONSerialization.data(withJSONObject: ["path": directory.path, "showOnboarding": false])
        var url = URLComponents(string: "raycast://extensions/raycast/developer/import-extension")!
        url.queryItems = [URLQueryItem(name: "context", value: String(decoding: context, as: UTF8.self))]
        return url.url!
    }

    static func prepare(archive: URL, directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Raycast's public importer accepts compiled directories, but currently
        // restricts opening .rayext archives to its internal builds.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, directory.path]
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw RaycastCommandError(message: "Could not unpack the Raycast extension: \(message)")
        }
        return try importURL(directory: directory)
    }
}
