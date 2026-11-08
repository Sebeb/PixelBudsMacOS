import Foundation
import HeadphoneCore
import ExtensionProtocol

/// Provider order and stable IDs define cycling, including unfamiliar modes.
enum NoiseShortcut {
    enum Target: String, CaseIterable {
        case off
        case ambient = "transparency"
        case noiseCancellation = "cancellation"
    }

    private static func availableModes(in snapshot: DeviceSnapshot) -> [NoiseModeDescriptor] {
        guard let descriptor = snapshot.profile.features.first(where: { $0.id == CommonFeature.noiseControl }),
              descriptor.access != .readOnly, descriptor.verification != .unsupported,
              snapshot.features.first(where: { $0.id == descriptor.id })?.availability == .ready else { return [] }
        return descriptor.noiseModes.filter { mode in descriptor.choices.contains { $0.id == mode.id } }
    }

    static func next(in snapshot: DeviceSnapshot, pending: NoiseMode?) -> NoiseMode? {
        guard case .choice(let current) = snapshot.features.first(where: { $0.id == CommonFeature.noiseControl })?.value else { return nil }
        let modes = availableModes(in: snapshot)
        guard modes.count > 1, let index = modes.firstIndex(where: { $0.id == (pending?.id ?? current) }) else { return nil }
        let next = modes[(index + 1) % modes.count]
        return NoiseMode(id: next.id, name: next.name, category: next.category)
    }

    static func next(in snapshot: DeviceSnapshot, pending: NoiseMode?, bothInCase: Bool) -> NoiseMode? {
        guard !bothInCase else { return nil }
        return next(in: snapshot, pending: pending)
    }

    static func mode(for target: Target, in snapshot: DeviceSnapshot, bothInCase: Bool) -> NoiseMode? {
        guard !bothInCase,
              let mode = availableModes(in: snapshot).first(where: { $0.category == target.rawValue }) else { return nil }
        return NoiseMode(id: mode.id, name: mode.name, category: mode.category)
    }
}

/// Confirmation belongs to shortcut feedback, never to the serialized write queue.
@MainActor
final class NoiseShortcutFeedback {
    private(set) var target: NoiseMode?
    private(set) var token: UUID?
    private var waiting: (context: SessionContext, revision: UInt64)?
    private var expiry: Task<Void, Never>?
    private let confirmed: (NoiseMode) -> Void

    init(confirmed: @escaping (NoiseMode) -> Void) { self.confirmed = confirmed }

    func begin(_ mode: NoiseMode) {
        cancel()
        target = mode
        token = UUID()
    }

    func cancel() {
        expiry?.cancel()
        expiry = nil
        waiting = nil
        target = nil
        token = nil
    }

    func completed(_ result: CommandResult, token: UUID, context: SessionContext,
                   revision: UInt64, snapshot: DeviceSnapshot?, timeout: Duration = .seconds(5)) {
        guard self.token == token else { return }
        if result.status == .confirmed { publish(); return }
        guard result.status == .accepted else { cancel(); return }
        waiting = (context, revision)
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard self?.token == token else { return }
            self?.cancel()
        }
        update(snapshot)
    }

    func update(_ snapshot: DeviceSnapshot?) {
        guard let waiting else { return }
        guard let snapshot, snapshot.context == waiting.context else { cancel(); return }
        if snapshot.revision > waiting.revision,
           snapshot.features.contains(where: {
               $0.id == CommonFeature.noiseControl && $0.availability == .ready && $0.value == target.map { .choice($0.id) }
           }) { publish() }
    }

    private func publish() {
        guard let target else { return }
        cancel()
        confirmed(target)
    }
}
