import Foundation

/// One runner per session coalesces undocking and refresh requests without retaining completed tasks.
actor GoogleHydration {
    private let operation: @Sendable () async -> Void
    private var runner: Task<Void, Never>?
    private var requested = false
    private var stopped = false
    init(operation: @escaping @Sendable () async -> Void) { self.operation = operation }
    func request() {
        guard !stopped else { return }
        requested = true
        guard runner == nil else { return }
        runner = Task { await drain() }
    }
    private func drain() async {
        while requested && !stopped && !Task.isCancelled {
            requested = false
            await operation()
        }
        runner = nil
    }
    func stop() async {
        stopped = true; requested = false
        let runner = self.runner
        runner?.cancel()
        await runner?.value
    }
}
