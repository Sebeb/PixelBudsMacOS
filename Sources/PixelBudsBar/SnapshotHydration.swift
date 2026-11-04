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

/// Coalesces refresh requests without overlapping reads on the same connection.
@MainActor
final class SettingsRefreshCoordinator<Session: AnyObject> {
    private final class Run {
        let session: Session
        var requested = false
        init(_ session: Session) { self.session = session }
    }
    private var active: Run?

    func refresh(session: Session, isCurrent: () -> Bool, pass: () async -> Void) async {
        guard !Task.isCancelled, isCurrent() else { return }
        if let active, active.session === session {
            active.requested = true
            return
        }
        let run = Run(session)
        active = run
        defer { if active === run { active = nil } }
        repeat {
            run.requested = false
            await pass()
            // A replacement session owns its own pending request and cleanup.
            guard active === run, !Task.isCancelled, isCurrent() else { return }
        } while run.requested
    }
}
