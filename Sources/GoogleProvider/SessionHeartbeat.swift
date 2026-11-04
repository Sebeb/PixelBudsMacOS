import Foundation
import ExtensionProtocol

/// A brief radio hiccup should not discard healthy firmware subscriptions.
struct SessionHeartbeat {
    static let transientFailureLimit = 3
    private(set) var consecutiveFailures = 0

    mutating func check(probe: () async throws -> Void) async throws {
        do {
            try await probe()
            consecutiveFailures = 0
        } catch {
            guard error as? IPCError == .transportUnderrun else { throw error }
            consecutiveFailures += 1
            guard consecutiveFailures < Self.transientFailureLimit else { throw error }
        }
    }
}
