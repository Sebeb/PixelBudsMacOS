import XCTest
@testable import PixelBudsBar

final class RaycastTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1000)

    private func request(_ command: String = "off", token: String = "secret", deadline: String = "1008", method: String = "POST") -> Data {
        Data("\(method) /command/\(command) HTTP/1.1\r\nAuthorization: Bearer \(token)\r\nX-Command-Deadline: \(deadline)\r\n\r\n".utf8)
    }

    func testEverySupportedCommandParses() throws {
        for command in RaycastCommand.allCases {
            XCTAssertEqual(try RaycastBridgeRequest.parse(request(command.rawValue), token: "secret", now: now).command, command)
        }
    }

    func testRejectsUnauthorizedMalformedAndExpiredRequests() {
        for data in [request(token: "wrong"), request("unknown"), request(method: "GET"),
                     request(deadline: "999"), request(deadline: "1016"), request(deadline: "nan"),
                     Data("POST".utf8)] {
            XCTAssertThrowsError(try RaycastBridgeRequest.parse(data, token: "secret", now: now))
        }
    }

    @MainActor
    func testDisconnectedRingFailsWithoutStartingConnection() async {
        let model = BudsViewModel()
        for command in [RaycastCommand.ringBoth, .ringLeft, .ringRight, .stopRinging] {
            do {
                try await model.performRaycastCommand(command, deadline: Date().addingTimeInterval(8))
                XCTFail("Disconnected ring must not succeed")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("not queued"))
            }
            XCTAssertEqual(model.connectionState, .idle)
        }
    }

    func testInstallerExtractsProductionBundleAndEscapesImportPath() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let archive = root.appendingPathComponent("Sources/PixelBudsBar/Resources/PixelBudsBar.rayext")
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("Raycast test & \"quoted\" " + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        let url = try RaycastInstaller.prepare(archive: archive, directory: destination)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "/raycast/developer/import-extension")
        let context = try XCTUnwrap(components.queryItems?.first(where: { $0.name == "context" })?.value)
        let json = try JSONSerialization.jsonObject(with: Data(context.utf8)) as! [String: Any]
        XCTAssertEqual(json["path"] as? String, destination.path)
        XCTAssertEqual(json["showOnboarding"] as? Bool, false)
        for command in RaycastCommand.allCases {
            XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent(command.rawValue + ".js").path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent("assets/" + command.rawValue + ".png").path))
        }
    }

    func testBundledExtensionContainsAllCommands() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Raycast/package.json"))) as! [String: Any]
        let commands = manifest["commands"] as! [[String: Any]]
        XCTAssertEqual(Set(commands.compactMap { $0["name"] as? String }), Set(RaycastCommand.allCases.map(\.rawValue)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/PixelBudsBar/Resources/PixelBudsBar.rayext").path))
    }
}
