import XCTest
import CoreAudio
@testable import PixelBudsBar

final class OutputSpectrumFFTTests: XCTestCase {
    func testSinesLandInLogarithmicBandsAtDifferentRates() {
        let fft = OutputSpectrumFFT()
        for rate in [44100.0, 48000.0, 96000.0] {
            for frequency in [100.0, 1000.0, 10000.0] {
                let samples = (0..<OutputSpectrumFFT.sampleCount).map {
                    Float(0.5 * sin(2 * .pi * frequency * Double($0) / rate))
                }
                let levels = fft.analyze(samples, sampleRate: rate)
                let peak = levels.indices.max(by: { levels[$0] < levels[$1] })!
                let expected = Int(log(frequency / 20) / log(1000) * 64)
                XCTAssertLessThanOrEqual(abs(peak - expected), 1)
                XCTAssertGreaterThan(levels[peak], 0.85)
                XCTAssertTrue(levels.allSatisfy { $0.isFinite && (0...1).contains($0) })
            }
        }
    }

    func testSilenceAndNonfiniteSamplesCannotInventSignal() {
        let fft = OutputSpectrumFFT()
        for value: Float in [0, .nan, .infinity] {
            XCTAssertEqual(fft.analyze(Array(repeating: value, count: OutputSpectrumFFT.sampleCount), sampleRate: 48000), Array(repeating: 0, count: 64))
        }
    }

    func testAmplitudeAndNyquistLimits() {
        let fft = OutputSpectrumFFT()
        func level(_ amplitude: Double) -> Double {
            fft.analyze((0..<OutputSpectrumFFT.sampleCount).map {
                Float(amplitude * sin(2 * .pi * 1000 * Double($0) / 48000))
            }, sampleRate: 48000).max()!
        }
        XCTAssertEqual(level(0.5) - level(0.05), 0.25, accuracy: 0.005)
        let lowRate = fft.analyze(Array(repeating: 1, count: OutputSpectrumFFT.sampleCount), sampleRate: 16000)
        XCTAssertEqual(lowRate.last, 0)
    }
}

@MainActor
final class OutputSpectrumMonitorTests: XCTestCase {
    func testCreationIsPassiveAndStartIsIdempotent() async {
        let source = SpectrumCaptureStub()
        var creations = 0
        let monitor = OutputSpectrumMonitor { creations += 1; return source }
        XCTAssertEqual(creations, 0)
        XCTAssertEqual(monitor.state, .inactive)
        monitor.start()
        monitor.start()
        await settle()
        XCTAssertEqual(creations, 1)
        XCTAssertEqual(source.starts, 1)
        source.complete()
        await settle()
        XCTAssertEqual(monitor.state, .running)
        monitor.stop()
        XCTAssertEqual(source.stops, 1)
        XCTAssertEqual(monitor.bins, Array(repeating: 0, count: 64))
    }

    func testStopFencesLateStartAndSamplesAcrossReplacement() async {
        let first = SpectrumCaptureStub()
        let second = SpectrumCaptureStub()
        var sources = [first, second]
        let monitor = OutputSpectrumMonitor { sources.removeFirst() }
        monitor.start()
        await settle()
        monitor.stop()
        monitor.start()
        await settle()
        first.complete()
        first.deliver?(.success(Array(repeating: 1, count: 64)))
        await settle()
        XCTAssertEqual(monitor.state, .starting)
        XCTAssertEqual(monitor.bins, Array(repeating: 0, count: 64))
        second.complete()
        await settle()
        XCTAssertEqual(monitor.state, .running)
        monitor.stop()
    }

    func testFailureIsVisibleAndLateCallbacksAreFenced() async {
        let source = SpectrumCaptureStub()
        let monitor = OutputSpectrumMonitor { source }
        monitor.start()
        await settle()
        source.complete()
        await settle()
        source.deliver?(.failure(NSError(domain: "capture", code: 1)))
        await settle()
        guard case .unavailable = monitor.state else { return XCTFail("Expected capture failure") }
        source.deliver?(.success(Array(repeating: 1, count: 64)))
        await settle()
        XCTAssertEqual(monitor.bins, Array(repeating: 0, count: 64))
        XCTAssertEqual(source.stops, 1)
    }

    func testFailureWinsOverFramesBeforeMainDelivery() async {
        let source = SpectrumCaptureStub()
        let monitor = OutputSpectrumMonitor { source }
        monitor.start()
        await settle()
        source.complete()
        await settle()
        // All three updates precede the queued main-thread delivery block.
        source.deliver?(.success(Array(repeating: 0.5, count: 64)))
        source.deliver?(.failure(NSError(domain: "capture", code: 2)))
        source.deliver?(.success(Array(repeating: 1, count: 64)))
        await settle()
        guard case .unavailable = monitor.state else { return XCTFail("Failure must be terminal") }
        XCTAssertEqual(monitor.bins, Array(repeating: 0, count: 64))
        XCTAssertEqual(source.stops, 1)
    }

    func testStartupFailureRejectsLateFrames() async {
        let source = SpectrumCaptureStub()
        let monitor = OutputSpectrumMonitor { source }
        monitor.start()
        await settle()
        source.continuation?.resume(throwing: NSError(domain: "capture", code: 3))
        source.continuation = nil
        await settle()
        source.deliver?(.success(Array(repeating: 1, count: 64)))
        await settle()
        guard case .unavailable = monitor.state else { return XCTFail("Expected startup failure") }
        XCTAssertEqual(monitor.bins, Array(repeating: 0, count: 64))
    }

    private func settle() async {
        // Includes main dispatch delivery, without invoking any native capture API.
        try? await Task.sleep(for: .milliseconds(20))
    }
}

private final class SpectrumCaptureStub: OutputSpectrumCapture {
    var starts = 0
    var stops = 0
    var deliver: (@Sendable (Result<[Double], Error>) -> Void)?
    var continuation: CheckedContinuation<Void, Error>?
    func start(deliver: @escaping @Sendable (Result<[Double], Error>) -> Void) async throws {
        starts += 1
        self.deliver = deliver
        try await withCheckedThrowingContinuation { continuation = $0 }
    }
    func stop() { stops += 1 }
    func complete() { continuation?.resume(); continuation = nil }
}

final class OutputSpectrumSamplesTests: XCTestCase {
    func testMissingBuffersDecayThenReportUnavailable() throws {
        let samples = OutputSpectrumSamples(sampleRate: 48000)
        let result = SpectrumResultBox()
        var sine = (0..<OutputSpectrumFFT.sampleCount).map {
            Float(0.5 * sin(2 * .pi * 1000 * Double($0) / 48000))
        }
        sine.withUnsafeMutableBytes { bytes in
            var buffers = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            samples.append(&buffers)
        }
        samples.publish { result.value = $0 }
        let peak = try XCTUnwrap(result.value).get().max()!
        samples.publish { result.value = $0 }
        XCTAssertEqual(try XCTUnwrap(result.value).get().max()!, peak * 0.8, accuracy: 0.001)
        for _ in 1..<60 { samples.publish { result.value = $0 } }
        guard case .failure = result.value else { return XCTFail("Expected missing-buffer error") }
    }

    func testReceivedSilentBuffersAreValidSilence() throws {
        let samples = OutputSpectrumSamples(sampleRate: 48000)
        let result = SpectrumResultBox()
        var silence = [Float](repeating: 0, count: 1024)
        for _ in 0..<80 {
            silence.withUnsafeMutableBytes { bytes in
                var buffers = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
                samples.append(&buffers)
            }
            samples.publish { result.value = $0 }
        }
        XCTAssertEqual(try XCTUnwrap(result.value).get(), Array(repeating: 0, count: 64))
    }
}

// The sample tests call their delivery closures synchronously on one thread.
private final class SpectrumResultBox: @unchecked Sendable {
    var value: Result<[Double], Error>?
}

final class OutputSpectrumFormatTests: XCTestCase {
    func testRateAndLayoutChangesInvalidateAnalysis() {
        let original = AudioStreamBasicDescription(mSampleRate: 48000,
            mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        XCTAssertFalse(OutputSpectrumFormat.hasChanged(from: original, to: original))
        let fields: [WritableKeyPath<AudioStreamBasicDescription, UInt32>] = [
            \.mFormatID, \.mFormatFlags, \.mBytesPerPacket, \.mFramesPerPacket,
            \.mBytesPerFrame, \.mChannelsPerFrame, \.mBitsPerChannel
        ]
        for field in fields {
            var changed = original
            changed[keyPath: field] += 1
            XCTAssertTrue(OutputSpectrumFormat.hasChanged(from: original, to: changed))
        }
        var hfp = original
        hfp.mSampleRate = 16000
        XCTAssertTrue(OutputSpectrumFormat.hasChanged(from: original, to: hfp))
        var reserved = original
        reserved.mReserved = 1
        XCTAssertFalse(OutputSpectrumFormat.hasChanged(from: original, to: reserved))
    }
}
