import Foundation
import HeadphoneCore

public enum WireMethod {
    public static let handshake = "handshake"
    public static let openSession = "session.open"
    public static let closeSession = "session.close"
    public static let command = "command"
    public static let refresh = "refresh"
    public static let transportOpen = "transport.open"
    public static let transportWrite = "transport.write"
    public static let transportClose = "transport.close"
    public static let sessionStatus = "session.status"
    public static let snapshot = "state.snapshot"
    public static let input = "input"
    public static let transportBytes = "transport.bytes"
    public static let transportLost = "transport.lost"
}

public struct Handshake: Codable, Sendable {
    public var instanceID: UUID
    public var extensionID: String
    public var version: ExtensionVersion
    public var protocolVersions: [Int]
    public var services: [String]
    public init(instanceID: UUID, extensionID: String, version: ExtensionVersion, protocolVersions: [Int], services: [String]) {
        self.instanceID = instanceID; self.extensionID = extensionID; self.version = version
        self.protocolVersions = protocolVersions; self.services = services
    }
}
public struct HandshakeReply: Codable, Sendable {
    public var protocolVersion: Int
    public var extensionID: String
    public var version: ExtensionVersion
    public init(protocolVersion: Int, extensionID: String, version: ExtensionVersion) {
        self.protocolVersion = protocolVersion; self.extensionID = extensionID; self.version = version
    }
}
public struct OpenSession: Codable, Sendable {
    public var context: SessionContext
    public var device: DeviceIdentity
    public var modelID: String
    public init(context: SessionContext, device: DeviceIdentity, modelID: String) {
        self.context = context; self.device = device; self.modelID = modelID
    }
}
public struct Empty: Codable, Sendable { public init() {} }
public enum DeviceOperation: Codable, Equatable, Sendable {
    case set(featureID: String, value: FeatureValue)
    case find(componentIDs: [String], active: Bool)
    case refresh(featureIDs: [String])
}
public enum CommandStatus: String, Codable, Sendable {
    case accepted, confirmed, rejected, timedOut, cancelled, superseded
}
public struct CommandResult: Codable, Sendable {
    public var status: CommandStatus
    public var message: String?
    /// Only idempotent settings may use this hint within the same live session.
    public var retryable: Bool
    public init(status: CommandStatus, message: String? = nil, retryable: Bool = false) {
        self.status = status; self.message = message; self.retryable = retryable
    }
    private enum CodingKeys: String, CodingKey { case status, message, retryable }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        status = try values.decode(CommandStatus.self, forKey: .status)
        message = try values.decodeIfPresent(String.self, forKey: .message)
        // Existing version-one helpers do not send a retry hint.
        retryable = try values.decodeIfPresent(Bool.self, forKey: .retryable) ?? false
    }
}
public struct TransportOpen: Codable, Sendable {
    public var serviceID: String
    public var optional: Bool
    public init(serviceID: String, optional: Bool = false) { self.serviceID = serviceID; self.optional = optional }
}
public struct TransportChannel: Codable, Sendable {
    public var id: UUID
    public init(id: UUID) { self.id = id }
}
public struct TransportBytes: Codable, Sendable {
    public var channelID: UUID
    public var bytes: Data
    public init(channelID: UUID, bytes: Data) { self.channelID = channelID; self.bytes = bytes }
}

/// Implementations authorize the selected session and declared service before opening.
/// Active baseband-connect permission is owned by the host, never requested by a helper.
public protocol HostTransportBroker: Sendable {
    func open(_ request: TransportOpen, context: SessionContext) async throws -> TransportChannel
    func write(_ request: TransportBytes, context: SessionContext) async throws
    func close(_ channel: TransportChannel, context: SessionContext) async
    func closeSession(_ context: SessionContext) async
}

public struct WireEnvelope: Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case request, response, event, cancel }
    public var version: Int
    public var instanceID: UUID
    public var context: SessionContext?
    public var id: UUID
    public var kind: Kind
    public var method: String
    public var deadline: Date?
    public var revision: UInt64?
    public var payload: Data
    public var error: String?
    public var errorCode: String?
    public init(version: Int = 1, instanceID: UUID, context: SessionContext? = nil,
                id: UUID = UUID(), kind: Kind, method: String, deadline: Date? = nil,
                revision: UInt64? = nil, payload: Data = Data(), error: String? = nil, errorCode: String? = nil) {
        self.version = version; self.instanceID = instanceID; self.context = context
        self.id = id; self.kind = kind; self.method = method; self.deadline = deadline
        self.revision = revision; self.payload = payload; self.error = error; self.errorCode = errorCode
    }
    public func decode<T: Decodable>(_ type: T.Type) throws -> T { try JSONDecoder().decode(type, from: payload) }
}

public enum IPCError: Error, Equatable {
    case closed, malformedFrame, oversizedFrame, overloaded, timedOut, staleSession, incompatible, transportUnderrun, remote(String)
}

public struct FrameDecoder {
    public static let maximumFrameSize = 1_048_576
    private var buffer = Data()
    public init() {}
    public mutating func append(_ bytes: Data) throws -> [WireEnvelope] {
        buffer.append(bytes)
        var messages: [WireEnvelope] = []
        while buffer.count >= 4 {
            let length = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard length > 0, length <= Self.maximumFrameSize else { throw IPCError.oversizedFrame }
            guard buffer.count >= 4 + length else { break }
            do { messages.append(try JSONDecoder().decode(WireEnvelope.self, from: buffer.subdata(in: 4..<(4 + length)))) }
            catch { throw IPCError.malformedFrame }
            buffer = Data(buffer.dropFirst(4 + length))
        }
        guard buffer.count <= Self.maximumFrameSize + 4 else { throw IPCError.oversizedFrame }
        return messages
    }
    public var hasPartialFrame: Bool { !buffer.isEmpty }
    public static func encode(_ envelope: WireEnvelope) throws -> Data {
        let payload = try JSONEncoder().encode(envelope)
        guard payload.count <= maximumFrameSize else { throw IPCError.oversizedFrame }
        let n = UInt32(payload.count)
        return Data([UInt8(n >> 24), UInt8((n >> 16) & 255), UInt8((n >> 8) & 255), UInt8(n & 255)]) + payload
    }
}

public struct SessionStatus: Codable, Sendable {
    public enum State: String, Codable, Sendable { case loading, ready, failed, closed }
    public var state: State
    public var reason: String?
    public init(state: State, reason: String? = nil) { self.state = state; self.reason = reason }
}
