import Foundation

/// Serializes device commands in arrival order. Release hands ownership straight to the
/// next waiter, so a newcomer can never slip in between, and a waiter cancelled while
/// queued (for example by its host deadline) leaves the queue without ever owning it.
actor CommandGate {
    private var owned = false
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []
    private var closed = false

    var queuedCount: Int { waiters.count }

    /// Returns true once the caller owns the gate; false if it was cancelled or closed first.
    /// A true result obliges the caller to `release()`.
    func acquire() async -> Bool {
        guard !closed, !Task.isCancelled else { return false }
        if !owned { owned = true; return true }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters.append((id, continuation))
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    func release() {
        if waiters.isEmpty { owned = false; return }
        // Ownership transfers without ever becoming free.
        waiters.removeFirst().continuation.resume(returning: true)
    }

    /// Fails every queued waiter; the current owner still releases normally.
    func close() {
        closed = true
        let pending = waiters; waiters.removeAll()
        pending.forEach { $0.continuation.resume(returning: false) }
    }

    private func cancel(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(returning: false)
    }
}
