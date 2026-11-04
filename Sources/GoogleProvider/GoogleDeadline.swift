import Foundation
import ExtensionProtocol

/// Firmware can accept a byte write and then remain silent indefinitely.
func googleDeadline<Value: Sendable>(_ seconds: Double = 5,
                                     operation: @escaping @Sendable () async throws -> Value) async throws -> Value {
    try await withThrowingTaskGroup(of: Value.self) { group in
        group.addTask { try await operation() }
        group.addTask { try await Task.sleep(for: .seconds(seconds)); throw IPCError.timedOut }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}
