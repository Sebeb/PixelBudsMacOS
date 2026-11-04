import AppKit
import Network
import OSLog

private let raycastLog = Logger(subsystem: "com.kshmlg.PixelBudsBar", category: "raycast")

struct RaycastBridgeRequest {
    let command: RaycastCommand
    let deadline: Date

    static func parse(_ data: Data, token: String, now: Date = Date()) throws -> Self {
        guard let text = String(data: data, encoding: .utf8) else {
            throw RaycastCommandError(message: "Invalid request encoding.")
        }
        let lines = text.components(separatedBy: "\r\n")
        let route = lines[0].split(separator: " ")
        let headers = Dictionary(lines.dropFirst().compactMap { line -> (String, String)? in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return (line[..<colon].lowercased(), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }, uniquingKeysWith: { _, last in last })
        guard headers["authorization"] == "Bearer \(token)" else {
            throw RaycastCommandError(message: "Unauthorized command.")
        }
        guard route.count == 3, route[0] == "POST", route[2] == "HTTP/1.1",
              route[1].hasPrefix("/command/"),
              let command = RaycastCommand(rawValue: String(route[1].dropFirst(9))),
              let timestamp = headers["x-command-deadline"].flatMap(Double.init) else {
            throw RaycastCommandError(message: "Unknown or malformed command.")
        }
        let deadline = Date(timeIntervalSince1970: timestamp)
        guard deadline > now, deadline.timeIntervalSince(now) <= 15 else {
            throw RaycastCommandError(message: "Command expired. Run it again.")
        }
        return Self(command: command, deadline: deadline)
    }
}

/// Binds only to loopback. The per-launch credential is readable only by this user.
@MainActor
final class RaycastBridge {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PixelBudsBar", isDirectory: true)
    }
    static var discoveryURL: URL { directory.appendingPathComponent("raycast-bridge.json") }

    private var listener: NWListener?
    private let token = UUID().uuidString + UUID().uuidString
    private var busy = false
    private let model: BudsViewModel

    init(model: BudsViewModel) { self.model = model }

    func start() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                if case .ready = state, let port = listener.port {
                    do {
                        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true,
                                                                attributes: [.posixPermissions: 0o700])
                        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Self.directory.path)
                        let data = try JSONSerialization.data(withJSONObject: [
                            "port": Int(port.rawValue), "token": self.token,
                            "appPath": Bundle.main.bundleURL.path,
                        ])
                        try data.write(to: Self.discoveryURL, options: .atomic)
                        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.discoveryURL.path)
                    } catch {
                        NSLog("Raycast bridge discovery failed: %@", error.localizedDescription)
                        self.stop()
                    }
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.receive(connection, buffer: Data()) }
        }
        listener.start(queue: .main)
    }

    func stop() {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        // A second app instance must not delete another instance's discovery file.
        if let data = try? Data(contentsOf: Self.discoveryURL),
           let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           info["token"] as? String == token {
            try? FileManager.default.removeItem(at: Self.discoveryURL)
        }
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        if buffer.isEmpty {
            connection.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 16) { connection.cancel() }
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                var buffer = buffer
                if let data { buffer.append(data) }
                guard buffer.count <= 8192, error == nil else { connection.cancel(); return }
                if buffer.range(of: Data("\r\n\r\n".utf8)) != nil {
                    await self.dispatch(buffer, connection: connection)
                } else if complete {
                    connection.cancel()
                } else {
                    self.receive(connection, buffer: buffer)
                }
            }
        }
    }

    private func dispatch(_ data: Data, connection: NWConnection) async {
        do {
            let request = try RaycastBridgeRequest.parse(data, token: token)
            raycastLog.info("Received command: \(request.command.rawValue, privacy: .public)")
            guard !busy else { throw RaycastCommandError(message: "Another command is running. Try again shortly.") }
            busy = true
            defer { busy = false }
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { @MainActor [model] in
                    try await model.performRaycastCommand(request.command, deadline: request.deadline)
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(max(0, request.deadline.timeIntervalSinceNow)))
                    throw RaycastCommandError(message: "Command timed out. The buds may have received it; check their state before retrying.")
                }
                defer { group.cancelAll() }
                try await group.next()
            }
            raycastLog.info("Command completed: \(request.command.rawValue, privacy: .public)")
            reply(connection, success: true, message: request.command.isRing ? "Ring command sent" : "Noise control updated")
        } catch {
            raycastLog.error("Command failed: \(error.localizedDescription, privacy: .public)")
            reply(connection, success: false, message: error.localizedDescription)
        }
    }

    private func reply(_ connection: NWConnection, success: Bool, message: String) {
        let body = try! JSONSerialization.data(withJSONObject: ["success": success, "message": message])
        var response = Data("HTTP/1.1 \(success ? "200 OK" : "400 Bad Request")\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
}
