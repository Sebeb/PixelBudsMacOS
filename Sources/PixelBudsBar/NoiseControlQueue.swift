import Foundation
import MaestroIOBluetooth

/// Keeps the latest choice separate from confirmed telemetry until firmware accepts it.
@MainActor
final class NoiseControlQueue<Session: AnyObject> {
    private(set) var pending: MaestroPw_AncState?
    private var revision = 0
    private var generation = 0
    private var session: Session?
    private var bothInCase = true
    private var task: Task<Void, Never>?
    private let retryDelay: Duration
    private let write: (Session, MaestroPw_AncState) async throws -> Void
    private let selectionChanged: (MaestroPw_AncState?) -> Void
    private let succeeded: (MaestroPw_AncState) -> Void
    private let failed: (Error) -> Void

    init(retryDelay: Duration = .seconds(2),
         write: @escaping (Session, MaestroPw_AncState) async throws -> Void,
         selectionChanged: @escaping (MaestroPw_AncState?) -> Void,
         succeeded: @escaping (MaestroPw_AncState) -> Void,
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

    func select(_ state: MaestroPw_AncState) {
        revision += 1
        pending = state
        selectionChanged(state)
        drain()
    }

    func reset() {
        generation += 1
        task?.cancel()
        task = nil
        session = nil
        pending = nil
        bothInCase = true
        selectionChanged(nil)
    }

    private func drain() {
        // OOBE head events cannot be subscribed to safely on supported firmware.
        // Placement gates docked buds; a successful write is the readiness signal.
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
                        self.failed(error)
                        return
                    }
                }
            }
        }
    }

    private static func shouldRetry(_ error: Error) -> Bool {
        if let rpc = error as? RpcError, case .serverError(let status) = rpc {
            return status == 9 || status == 14
        }
        // Preserve the choice across transient RFCOMM write failures, too.
        return (error as NSError).domain == "RFCOMMTransport"
    }
}
