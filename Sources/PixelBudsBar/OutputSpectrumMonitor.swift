import Combine
import Foundation

/// App output before headphone hardware EQ, not an acoustic measurement.
/// Only an explicit user action should call start(). Owners must stop on disappearance,
/// device selection changes and application termination. No opt-in is persisted here.
@MainActor
final class OutputSpectrumMonitor: ObservableObject {
    enum State: Equatable {
        case inactive, starting, running
        case unavailable(String)
    }

    @Published private(set) var state: State = .inactive
    @Published private(set) var bins = Array(repeating: 0.0, count: 64)
    private let makeCapture: () -> OutputSpectrumCapture
    private var capture: OutputSpectrumCapture?
    private var generation = UUID()
    private var task: Task<Void, Never>?

    init(makeCapture: @escaping () -> OutputSpectrumCapture = { OutputSpectrumNativeCapture() }) {
        self.makeCapture = makeCapture
    }

    func start() {
        guard capture == nil else { return }
        let token = UUID()
        generation = token
        let source = makeCapture()
        capture = source
        state = .starting
        let delivery = OutputSpectrumDelivery { [weak self] values in
            guard let self, self.generation == token else { return }
            switch values {
            case .success(let bins): self.bins = bins
            case .failure(let error):
                self.stop()
                self.state = .unavailable(error.localizedDescription)
            }
        }
        task = Task { [weak self] in
            do {
                try await source.start { delivery.submit($0) }
                guard let self, self.generation == token else { return }
                self.state = .running
            } catch {
                source.stop()
                guard let self, self.generation == token else { return }
                self.generation = UUID()
                self.capture = nil
                self.bins = Array(repeating: 0, count: 64)
                self.state = .unavailable(error.localizedDescription)
            }
        }
    }

    func stop() {
        generation = UUID()
        task?.cancel()
        task = nil
        capture?.stop()
        capture = nil
        bins = Array(repeating: 0, count: 64)
        state = .inactive
    }

    deinit {
        task?.cancel()
        capture?.stop()
    }
}

protocol OutputSpectrumCapture: AnyObject {
    func start(deliver: @escaping @Sendable (Result<[Double], Error>) -> Void) async throws
    func stop()
}

/// Coalesces UI delivery to one queued main-thread block even when the UI is busy.
private final class OutputSpectrumDelivery: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: Result<[Double], Error>?
    private var scheduled = false
    private var terminal = false
    private let consume: @MainActor (Result<[Double], Error>) -> Void

    init(consume: @escaping @MainActor (Result<[Double], Error>) -> Void) {
        self.consume = consume
    }

    func submit(_ value: Result<[Double], Error>) {
        lock.lock()
        guard !terminal else {
            lock.unlock()
            return
        }
        if case .failure = value { terminal = true }
        latest = value
        let enqueue = !scheduled
        scheduled = true
        lock.unlock()
        guard enqueue else { return }
        DispatchQueue.main.async { [self] in
            lock.lock()
            let value = latest
            latest = nil
            scheduled = false
            lock.unlock()
            if let value { consume(value) }
        }
    }
}
