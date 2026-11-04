import CoreAudio
import Foundation

private struct OutputSpectrumError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Public SDK: AudioHardwareTapping.h (macOS 14.2), CATapDescription.h.
/// https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps
/// Requires NSAudioCaptureUsageDescription. Never creates a microphone input,
/// changes the default route, or mutes/replaces the original output.
/// This is the global process mix, including apps routed to other devices. Mono
/// mixdown can cancel opposite-phase channels. Zero-filled permission-denied
/// streams cannot be distinguished from real silence without private APIs.
/// HAL stop/destroy calls have no deadline API; cleanup is serialized off main,
/// but a stalled HAL cannot be given a hard wall-clock bound in this process.
final class OutputSpectrumNativeCapture: OutputSpectrumCapture, @unchecked Sendable {
    // All sessions share teardown ordering, including a rapid stop/start.
    private static let control = DispatchQueue(label: "OutputSpectrum.control")
    private let ioQueue = DispatchQueue(label: "OutputSpectrum.samples", qos: .userInitiated)
    private let cancellation = NSLock()
    private var cancelled = false
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var timer: DispatchSourceTimer?
    private var formatListener: AudioObjectPropertyListenerBlock?

    func start(deliver: @escaping @Sendable (Result<[Double], Error>) -> Void) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            Self.control.async { [self] in
                do {
                    guard !isCancelled else { throw CancellationError() }
                    guard #available(macOS 14.2, *) else {
                        throw OutputSpectrumError(message: "System audio requires macOS 14.2 or later.")
                    }
                    try open(deliver: deliver)
                    guard !isCancelled else { throw CancellationError() }
                    continuation.resume()
                } catch {
                    close()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        cancellation.lock()
        cancelled = true
        cancellation.unlock()
        Self.control.async { [self] in close() }
    }

    private var isCancelled: Bool {
        cancellation.lock()
        defer { cancellation.unlock() }
        return cancelled
    }

    @available(macOS 14.2, *)
    private func open(deliver: @escaping @Sendable (Result<[Double], Error>) -> Void) throws {
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.name = "System audio spectrum"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap), "Create audio tap")
        let format = try readFormat()
        let observedTap = tap
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.tap == observedTap, !self.isCancelled else { return }
            do {
                guard OutputSpectrumFormat.hasChanged(from: format, to: try self.readFormat()) else { return }
                deliver(.failure(OutputSpectrumError(message: "Audio format changed. Try again.")))
            } catch {
                deliver(.failure(error))
            }
            // Listener callbacks run on control, never the synchronous IO queue.
            self.close()
        }
        var address = Self.formatAddress
        try check(AudioObjectAddPropertyListenerBlock(tap, &address, Self.control, listener), "Watch audio format")
        formatListener = listener
        // Covers a change between the initial read and listener registration.
        guard !OutputSpectrumFormat.hasChanged(from: format, to: try readFormat()) else {
            throw OutputSpectrumError(message: "Audio format changed. Try again.")
        }
        guard format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mChannelsPerFrame == 1,
              format.mBytesPerFrame == 4,
              format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              format.mSampleRate.isFinite, format.mSampleRate > 0 else {
            throw OutputSpectrumError(message: "The system audio format is unavailable.")
        }
        let configuration: [String: Any] = [
            kAudioAggregateDeviceNameKey: "System audio spectrum",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            // Waiting for the first sound would make start unbounded during silence.
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]]
        ]
        try check(AudioHardwareCreateAggregateDevice(configuration as CFDictionary, &aggregate), "Create analysis input")
        let samples = OutputSpectrumSamples(sampleRate: format.mSampleRate)
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregate, ioQueue) { _, input, _, _, _ in
            // The supplied serial queue owns the preallocated ring and the timer.
            // No allocation, locking, FFT, Task creation or dispatch occurs here.
            samples.append(input)
        }, "Prepare audio capture")
        try check(AudioDeviceStart(aggregate, ioProc), "Start audio capture")
        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50))
        timer.setEventHandler { samples.publish(deliver) }
        self.timer = timer
        timer.resume()
    }

    private static var formatAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private func readFormat() throws -> AudioStreamBasicDescription {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        var address = Self.formatAddress
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format), "Read audio format")
        return format
    }

    private func close() {
        if let formatListener, tap != kAudioObjectUnknown {
            var address = Self.formatAddress
            AudioObjectRemovePropertyListenerBlock(tap, &address, Self.control, formatListener)
        }
        formatListener = nil
        timer?.cancel()
        timer = nil
        if aggregate != kAudioObjectUnknown, let ioProc {
            AudioDeviceStop(aggregate, ioProc)
            AudioDeviceDestroyIOProcID(aggregate, ioProc)
        }
        ioProc = nil
        if aggregate != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregate)
            aggregate = AudioObjectID(kAudioObjectUnknown)
        }
        if #available(macOS 14.2, *), tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private func check(_ status: OSStatus, _ operation: String) throws {
        guard status == noErr else {
            throw OutputSpectrumError(message: "\(operation) failed (\(status)). Check System Audio Recording access in System Settings.")
        }
    }
}

/// Accessed exclusively on the IO dispatch queue. The ring never escapes to the UI.
final class OutputSpectrumSamples {
    private var ring = [Float](repeating: 0, count: OutputSpectrumFFT.sampleCount)
    private var cursor = 0
    private var received = false
    private var ticksWithoutSamples = 0
    private var levels = [Double](repeating: 0, count: 64)
    private let sampleRate: Double
    private let fft = OutputSpectrumFFT()
    private var failed = false

    init(sampleRate: Double) { self.sampleRate = sampleRate }

    func append(_ input: UnsafePointer<AudioBufferList>) {
        guard input.pointee.mNumberBuffers == 1 else { return }
        let buffer = input.pointee.mBuffers
        guard let data = buffer.mData, buffer.mNumberChannels == 1 else { return }
        let count = min(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size, ring.count)
        let values = data.assumingMemoryBound(to: Float.self)
        for index in 0..<count {
            ring[cursor] = values[index]
            cursor = (cursor + 1) % ring.count
        }
        if count > 0 { received = true }
    }

    func publish(_ deliver: @Sendable (Result<[Double], Error>) -> Void) {
        guard !failed else { return }
        if received {
            ticksWithoutSamples = 0
            let ordered = Array(ring[cursor...]) + Array(ring[..<cursor])
            let fresh = fft.analyze(ordered, sampleRate: sampleRate)
            levels = zip(fresh, levels).map { max($0, $1 * 0.8) }
        } else {
            ticksWithoutSamples += 1
            levels = levels.map { $0 < 0.001 ? 0 : $0 * 0.8 }
        }
        received = false
        if ticksWithoutSamples >= 60 {
            failed = true
            deliver(.failure(OutputSpectrumError(message: "No system audio samples received. Check System Audio Recording access, then try again.")))
        } else {
            deliver(.success(levels))
        }
    }
}

/// Compare semantic fields only; reserved bytes are not part of the audio format.
enum OutputSpectrumFormat {
    static func hasChanged(from old: AudioStreamBasicDescription, to new: AudioStreamBasicDescription) -> Bool {
        old.mSampleRate != new.mSampleRate || old.mFormatID != new.mFormatID ||
        old.mFormatFlags != new.mFormatFlags || old.mBytesPerPacket != new.mBytesPerPacket ||
        old.mFramesPerPacket != new.mFramesPerPacket || old.mBytesPerFrame != new.mBytesPerFrame ||
        old.mChannelsPerFrame != new.mChannelsPerFrame || old.mBitsPerChannel != new.mBitsPerChannel
    }
}
