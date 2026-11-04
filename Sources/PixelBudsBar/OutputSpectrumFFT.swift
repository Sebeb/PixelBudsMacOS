import Accelerate
import Foundation

/// Hann-windowed FFT, peak magnitude per logarithmic band, mapped from -80...0 dBFS.
/// Low bands share FFT resolution; these are display levels, not calibrated SPL.
final class OutputSpectrumFFT {
    static let sampleCount = 8192
    static let binCount = 64
    private let transform = vDSP_create_fftsetup(13, FFTRadix(kFFTRadix2))!
    private var real = [Float](repeating: 0, count: sampleCount)
    private var imaginary = [Float](repeating: 0, count: sampleCount)
    private var outReal = [Float](repeating: 0, count: sampleCount)
    private var outImaginary = [Float](repeating: 0, count: sampleCount)
    private let window: [Float] = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: sampleCount, isHalfWindow: false)

    deinit { vDSP_destroy_fftsetup(transform) }

    func analyze(_ samples: [Float], sampleRate: Double) -> [Double] {
        guard samples.count == Self.sampleCount, sampleRate.isFinite, sampleRate > 0 else {
            return Array(repeating: 0, count: Self.binCount)
        }
        for index in samples.indices {
            real[index] = samples[index].isFinite ? samples[index] * window[index] : 0
            imaginary[index] = 0
        }
        real.withUnsafeMutableBufferPointer { r in
            imaginary.withUnsafeMutableBufferPointer { i in
                outReal.withUnsafeMutableBufferPointer { or in
                    outImaginary.withUnsafeMutableBufferPointer { oi in
                        var input = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                        var output = DSPSplitComplex(realp: or.baseAddress!, imagp: oi.baseAddress!)
                        vDSP_fft_zop(transform, &input, 1, &output, 1, 13, FFTDirection(FFT_FORWARD))
                    }
                }
            }
        }
        return (0..<Self.binCount).map { bin in
            let low = 20 * pow(1000, Double(bin) / 64)
            let high = 20 * pow(1000, Double(bin + 1) / 64)
            guard low < sampleRate / 2 else { return 0 }
            let first = max(1, Int(ceil(low * Double(Self.sampleCount) / sampleRate)))
            let last = min(Self.sampleCount / 2 - 1, max(first, Int(ceil(high * Double(Self.sampleCount) / sampleRate)) - 1))
            guard first <= last else { return 0 }
            var peak: Float = 0
            for index in first...last {
                peak = max(peak, hypot(outReal[index], outImaginary[index]))
            }
            let amplitude = Double(peak) * 4 / Double(Self.sampleCount)
            return min(1, max(0, (20 * log10(max(amplitude, 0.0001)) + 80) / 80))
        }
    }
}
