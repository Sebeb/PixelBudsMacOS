import Foundation

/// Optional reads yield to subscription updates and optimistic user writes.
@MainActor
enum SnapshotHydration {
    static func fillMissing<Value>(
        _ field: WritableKeyPath<BudsViewModel.BudsSnapshot, Value?>,
        read: () async throws -> Value,
        current: () -> BudsViewModel.BudsSnapshot?,
        publish: (BudsViewModel.BudsSnapshot) -> Void
    ) async {
        guard !Task.isCancelled, let before = current(), before[keyPath: field] == nil else { return }
        guard let value = try? await read(), !Task.isCancelled,
              var latest = current(), latest[keyPath: field] == nil else { return }
        latest[keyPath: field] = value
        latest.updatedAt = Date()
        publish(latest)
    }
}
