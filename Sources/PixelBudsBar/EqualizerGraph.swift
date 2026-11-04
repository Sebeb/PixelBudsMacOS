import SwiftUI
import HeadphoneCore

/// Coordinates describe band settings, not a measured acoustic response.
enum EqualizerGeometry {
    static func xPositions(_ bands: [EQBandDescriptor]) -> [Double] {
        let frequencies = bands.compactMap(\.frequencyHz)
        if frequencies.count == bands.count, let first = frequencies.first, let last = frequencies.last,
           frequencies.allSatisfy({ $0.isFinite && $0 > 0 }), first > 0, last > first, zip(frequencies, frequencies.dropFirst()).allSatisfy({ $0 < $1 }) {
            return frequencies.map { (log10($0) - log10(first)) / (log10(last) - log10(first)) }
        }
        return bands.indices.map { bands.count > 1 ? Double($0) / Double(bands.count - 1) : 0.5 }
    }

    static func snapped(_ value: Double, range: NumericRange) -> Double {
        let bounded = min(range.maximum, max(range.minimum, value))
        guard range.step > 0 else { return bounded }
        return min(range.maximum, max(range.minimum,
            range.minimum + ((bounded - range.minimum) / range.step).rounded() * range.step))
    }
}

struct EqualizerGraph: View {
    let bands: [EQBandDescriptor]
    let gains: [String: Double]
    var spectrum: [Double] = []
    var enabled = true
    var commit: ([String: Double]) -> Void
    @State private var gesture = EqualizerGesture()
    @FocusState private var focusedBand: String?

    private var validBands: [EQBandDescriptor] {
        bands.filter { $0.gain.minimum.isFinite && $0.gain.maximum.isFinite && $0.gain.step.isFinite
            && $0.gain.maximum > $0.gain.minimum && $0.gain.step > 0 }
    }
    private var values: [String: Double] { gesture.draft ?? gains }
    private var minimum: Double { min(0, validBands.map(\.gain.minimum).min() ?? -1) }
    private var maximum: Double { max(0, validBands.map(\.gain.maximum).max() ?? 1) }
    private var span: Double { max(1, maximum - minimum) }
    private func gain(_ band: EQBandDescriptor) -> Double { values[band.id].flatMap { $0.isFinite ? $0 : nil } ?? min(band.gain.maximum, max(band.gain.minimum, 0)) }
    private func y(_ value: Double, height: Double) -> Double { (maximum - value) / span * height }

    var body: some View {
        let bands = validBands
        return VStack(spacing: 8) {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width - 48)
                let height = max(1, geometry.size.height - 32)
                let xs = EqualizerGeometry.xPositions(bands)
                let points = bands.enumerated().map { index, band in
                    CGPoint(x: 24 + xs[index] * width, y: 16 + y(gain(band), height: height))
                }
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(0.025))
                    Canvas { context, size in
                        for fraction in [0.0, 0.25, 0.5, 0.75, 1.0] {
                            var line = Path()
                            let yy = 16 + fraction * height
                            line.move(to: CGPoint(x: 24, y: yy)); line.addLine(to: CGPoint(x: 24 + width, y: yy))
                            context.stroke(line, with: .color(.secondary.opacity(0.13)), lineWidth: 0.5)
                        }
                        for point in points {
                            var line = Path()
                            line.move(to: CGPoint(x: point.x, y: 16)); line.addLine(to: CGPoint(x: point.x, y: 16 + height))
                            context.stroke(line, with: .color(.secondary.opacity(0.1)), lineWidth: 0.5)
                        }
                        var zero = Path()
                        let zeroY = 16 + y(0, height: height)
                        zero.move(to: CGPoint(x: 24, y: zeroY)); zero.addLine(to: CGPoint(x: 24 + width, y: zeroY))
                        context.stroke(zero, with: .color(.secondary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        // Spectrum bins span log 20...20000 Hz. Unknown band frequencies cannot share that axis.
                        if spectrum.count > 1, bands.allSatisfy({ ($0.frequencyHz ?? 0).isFinite && ($0.frequencyHz ?? 0) > 0 }),
                           zip(bands, bands.dropFirst()).allSatisfy({ ($0.frequencyHz ?? 0) < ($1.frequencyHz ?? 0) }),
                           let low = bands.first?.frequencyHz, let high = bands.last?.frequencyHz, high > low {
                            var area = Path()
                            area.move(to: CGPoint(x: 24, y: height + 16))
                            for (index, bin) in spectrum.enumerated() where bin.isFinite {
                                let frequency = 20 * pow(1000, Double(index) / Double(spectrum.count - 1))
                                let x = (log10(frequency) - log10(low)) / (log10(high) - log10(low))
                                guard (0...1).contains(x) else { continue }
                                area.addLine(to: CGPoint(x: 24 + x * width,
                                    y: 16 + (1 - min(1, max(0, bin))) * height))
                            }
                            area.addLine(to: CGPoint(x: 24 + width, y: height + 16)); area.closeSubpath()
                            context.fill(area, with: .color(.accentColor.opacity(0.1)))
                        }
                        if let first = points.first {
                            var curve = Path(); curve.move(to: first)
                            for index in 1..<points.count {
                                let a = points[index - 1], b = points[index], mid = (a.x + b.x) / 2
                                curve.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
                            }
                            context.stroke(curve, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        }
                    }
                    ForEach(Array(bands.enumerated()), id: \.element.id) { index, band in
                        Circle().fill(Color.accentColor)
                            .overlay(Circle().stroke(.background, lineWidth: 2))
                            .frame(width: 12, height: 12).padding(8)
                            .contentShape(Rectangle())
                            .overlay(Circle().stroke(Color.accentColor.opacity(focusedBand == band.id ? 0.5 : 0), lineWidth: 2).allowsHitTesting(false))
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("equalizerGraph")).onChanged { event in
                                guard enabled else { return }
                                gesture.move(band: band, gains: gains, translation: event.translation.height, height: height, span: span)
                            }.onEnded { _ in
                                let result = gesture.finish(bandID: band.id)
                                if enabled, let result { commit(result) }
                            })
                            .focusable(enabled).focused($focusedBand, equals: band.id)
                            .onKeyPress(.upArrow) { adjust(band, by: 1); return .handled }
                            .onKeyPress(.downArrow) { adjust(band, by: -1); return .handled }
                            .accessibilityElement().accessibilityLabel(band.name)
                            .accessibilityValue(formatted(gain(band), unit: band.gain.unit))
                            .accessibilityHint(band.summary ?? "")
                            .accessibilityAdjustableAction { adjust(band, by: $0 == .increment ? 1 : -1) }
                            .help(["\(band.name): \(formatted(gain(band), unit: band.gain.unit))", band.summary].compactMap { $0 }.joined(separator: "\n"))
                            .position(points[index])
                    }
                }
                .coordinateSpace(name: "equalizerGraph")
            }
            .frame(height: 180)
            GeometryReader { geometry in
                let xs = EqualizerGeometry.xPositions(bands)
                ForEach(Array(bands.enumerated()), id: \.element.id) { index, band in
                    VStack(spacing: 3) {
                        Text(band.name).font(.system(size: bands.count > 7 ? 9 : 11)).lineLimit(1).minimumScaleFactor(0.7)
                        Text(gains[band.id] == nil && gesture.draft == nil ? "Unknown" : formatted(gain(band), unit: band.gain.unit))
                            .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .frame(width: bands.count > 7 ? 46 : 74)
                    .position(x: 24 + xs[index] * max(1, geometry.size.width - 48), y: 14)
                }
            }.frame(height: 32)
        }
        .opacity(enabled ? 1 : 0.5)
        .onChange(of: gains) { _, _ in cancel() }
        .onChange(of: bands) { _, _ in cancel() }
        .onChange(of: enabled) { _, _ in cancel() }
    }
    private func cancel() { gesture.cancel() }
    private func adjust(_ band: EQBandDescriptor, by direction: Double) {
        guard enabled else { return }
        var next = gains
        next[band.id] = EqualizerGeometry.snapped(gain(band) + direction * band.gain.step, range: band.gain)
        commit(next)
    }
    private func formatted(_ value: Double, unit: String?) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + (unit.map { " \($0)" } ?? "")
    }
}
