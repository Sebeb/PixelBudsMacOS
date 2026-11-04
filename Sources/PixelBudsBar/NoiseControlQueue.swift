import Foundation
import MaestroIOBluetooth

/// Keeps the latest choice separate from confirmed telemetry until firmware accepts it.
@MainActor
final class NoiseControlQueue<Session: AnyObject> {
    private(set) var pending: MaestroPw_AncState?
    private var revision = 0
    private var generation = 0
    private var session: Session?
    private var left: BudsViewModel.InEarState = .unknown
    private var right: BudsViewModel.InEarState = .unknown
    private var waitingForEar = false
    private var task: Task<Void, Never>?
    private let write: (Session, MaestroPw_AncState) async throws -> Void
    private let selectionChanged: (MaestroPw_AncState?) -> Void
    private let succeeded: (MaestroPw_AncState) -> Void
    private let failed: (Error) -> Void

    init(write: @escaping (Session, MaestroPw_AncState) async throws -> Void,
         selectionChanged: @escaping (MaestroPw_AncState?) -> Void,
         succeeded: @escaping (MaestroPw_AncState) -> Void,
         failed: @escaping (Error) -> Void) {
        self.write = write
        self.selectionChanged = selectionChanged
        self.succeeded = succeeded
        self.failed = failed
    }

    func update(session: Session, left: BudsViewModel.InEarState, right: BudsViewModel.InEarState) {
        if self.session !== session { reset(); self.session = session }
        self.left = left
        self.right = right
        if left == .inEar || right == .inEar { waitingForEar = false }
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
        waitingForEar = false
        selectionChanged(nil)
    }

    private func drain() {
        // Unknown sensors must permit a first attempt: OOBE only reports edges,
        // so connecting with buds already worn may never produce an on-head event.
        guard task == nil, pending != nil, let session, !waitingForEar,
              left != .outOfEar || right != .outOfEar else { return }
        let generation = generation
        task = Task {
            defer {
                if self.generation == generation { self.task = nil }
            }
            while self.generation == generation, !Task.isCancelled,
                  !self.waitingForEar,
                  self.left != .outOfEar || self.right != .outOfEar,
                  let state = self.pending {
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
                    if let rpc = error as? RpcError, case .serverError(9) = rpc,
                       self.left != .inEar, self.right != .inEar {
                        self.waitingForEar = true
                        return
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
}
