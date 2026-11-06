import Foundation
import HeadphoneCore
import ExtensionProtocol

/// Provider order and stable IDs define cycling, including unfamiliar modes.
enum NoiseShortcut {
    static func next(in snapshot: DeviceSnapshot, pending: NoiseMode?) -> NoiseMode? {
        guard let descriptor = snapshot.profile.features.first(where: { $0.id == CommonFeature.noiseControl }),
              descriptor.access != .readOnly, descriptor.verification != .unsupported,
              let state = snapshot.features.first(where: { $0.id == descriptor.id }),
              state.availability == .ready, case .choice(let current) = state.value else { return nil }
        let modes = descriptor.noiseModes.filter { mode in descriptor.choices.contains { $0.id == mode.id } }
        guard modes.count > 1, let index = modes.firstIndex(where: { $0.id == (pending?.id ?? current) }) else { return nil }
        let next = modes[(index + 1) % modes.count]
        return NoiseMode(id: next.id, name: next.name, category: next.category)
    }

    /// Accepted means transport success only. Wait for a newer canonical report.
    @MainActor
    static func confirm(_ result: CommandResult, mode: NoiseMode, after revision: UInt64,
                        timeout: Duration = .seconds(5),
                        snapshot: () throws -> DeviceSnapshot?) async throws {
        if result.status == .confirmed { return }
        guard result.status == .accepted else {
            throw ProviderCommandError(description: result.message ?? "Noise mode was not confirmed", retryable: result.retryable)
        }
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if let state = try snapshot(), state.revision > revision,
               state.features.contains(where: { $0.id == CommonFeature.noiseControl && $0.availability == .ready && $0.value == .choice(mode.id) }) { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw ProviderCommandError(description: "Noise mode confirmation timed out")
    }
}
