import Foundation
import HeadphoneCore

/// Keeps the latest choice separate from confirmed telemetry until firmware accepts it.
@MainActor
final class NoiseControlQueue<Session: AnyObject> {
    private(set) var pending: NoiseMode?
    private var revision = 0
    private var generation = 0
    private var session: Session?
    private var bothInCase = true
    private var task: Task<Void, Never>?
    private var callers: [Int: CheckedContinuation<Void, Error>] = [:]
    private let retryDelay: Duration
    private let write: (Session, NoiseMode) async throws -> Void
    private let selectionChanged: (NoiseMode?) -> Void
    private let succeeded: (NoiseMode) -> Void
    private let failed: (Error) -> Void

    init(retryDelay: Duration = .seconds(2),
         write: @escaping (Session, NoiseMode) async throws -> Void,
         selectionChanged: @escaping (NoiseMode?) -> Void,
         succeeded: @escaping (NoiseMode) -> Void,
         failed: @escaping (Error) -> Void) {
        self.retryDelay = retryDelay
        self.write = write
        self.selectionChanged = selectionChanged
        self.succeeded = succeeded
        self.failed = failed
    }

    func update(session: Session, bothInCase: Bool) {
        if self.session !== session { reset(); self.session = session }
        self.bothInCase = bothInCase
        drain()
    }

    func select(_ state: NoiseMode) {
        supersedeCallers()
        revision += 1
        pending = state
        selectionChanged(state)
        drain()
    }

    func selectAndWait(_ state: NoiseMode, deadline: Date) async throws {
        try Task.checkCancellation()
        supersedeCallers()
        revision += 1
        let owned = revision
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                callers[owned] = continuation
                pending = state
                selectionChanged(state)
                drain()
                Task {
                    do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) } catch { return }
                    expire(owned, error: ProviderCommandError(description: "Command expired"))
                }
            }
        } onCancel: { Task { @MainActor in self.expire(owned, error: CancellationError()) } }
    }
    private func supersedeCallers() {
        let previous = callers.values
        callers.removeAll()
        for caller in previous { caller.resume(throwing: ProviderCommandError(description: "A newer noise choice superseded this command")) }
    }
    private func expire(_ revision: Int, error: Error) {
        guard let caller = callers.removeValue(forKey: revision) else { return }
        caller.resume(throwing: error)
        if self.revision == revision {
            pending = nil
            selectionChanged(nil)
        }
    }

    func reset() {
        supersedeCallers()
        generation += 1
        task?.cancel()
        task = nil
        session = nil
        pending = nil
        bothInCase = true
        selectionChanged(nil)
    }

    private func drain() {
        // Keep a choice pending while every listening component is docked.
        guard task == nil, pending != nil, let session, !bothInCase else { return }
        let generation = generation
        task = Task {
            defer {
                if self.generation == generation { self.task = nil }
            }
            while self.generation == generation, !Task.isCancelled,
                  !self.bothInCase, let state = self.pending {
                let revision = self.revision
                do {
                    try await self.write(session, state)
                    guard self.generation == generation, !Task.isCancelled else { return }
                    self.callers.removeValue(forKey: revision)?.resume()
                    self.succeeded(state)
                    if self.revision == revision {
                        self.pending = nil
                        self.selectionChanged(nil)
                    }
                } catch {
                    guard self.generation == generation, !Task.isCancelled else { return }
                    if Self.shouldRetry(error) {
                        // Retry only while a choice is pending, never by opening
                        // another firmware subscription. Session heartbeat detects dead links.
                        do { try await Task.sleep(for: self.retryDelay) }
                        catch { return }
                        continue
                    }
                    // A superseded write must not discard or report an error for the newer choice.
                    if self.revision == revision {
                        self.pending = nil
                        self.selectionChanged(nil)
                        self.callers.removeValue(forKey: revision)?.resume(throwing: error)
                        self.failed(error)
                        return
                    }
                }
            }
        }
    }

    private static func shouldRetry(_ error: Error) -> Bool {
        if let error = error as? ProviderCommandError { return error.retryable }
        // Preserve the choice across transient RFCOMM write failures, too.
        return (error as NSError).domain == "RFCOMMTransport"
    }
}
