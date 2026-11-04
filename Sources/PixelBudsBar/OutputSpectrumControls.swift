import SwiftUI

struct OutputSpectrumControls: View {
    @ObservedObject var monitor: OutputSpectrumMonitor
    var separateGraph = false

    private var active: Bool {
        monitor.state == .running || monitor.state == .starting
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("Live spectrum", systemImage: "waveform.path")
                if monitor.state == .running {
                    Text("System audio").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if monitor.state == .starting { ProgressView().controlSize(.small) }
                Button(active ? "Stop" : "Start") {
                    if active { monitor.stop() } else { monitor.start() }
                }
                .accessibilityLabel(active ? "Stop live spectrum" : "Start live spectrum")
            }
            .help("Analyzes system audio locally before headphone EQ. Audio is not saved.")
            if case .unavailable(let message) = monitor.state {
                Text(message).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if separateGraph && monitor.state == .running {
                SystemAudioSpectrumView(bins: monitor.bins)
            }
        }
    }
}

/// A separate frequency axis avoids assigning invented Hz to named-only EQ bands.
struct SystemAudioSpectrumView: View {
    let bins: [Double]

    var body: some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                guard bins.count > 1 else { return }
                var area = Path()
                area.move(to: CGPoint(x: 0, y: size.height))
                for (index, level) in bins.enumerated() {
                    let value = level.isFinite ? min(1, max(0, level)) : 0
                    area.addLine(to: CGPoint(x: Double(index) / Double(bins.count - 1) * size.width,
                        y: (1 - value) * size.height))
                }
                area.addLine(to: CGPoint(x: size.width, y: size.height))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(Gradient(colors: [.accentColor.opacity(0.25), .accentColor.opacity(0.04)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
            .frame(height: 64)
            HStack {
                Text("20 Hz")
                Spacer()
                Text("20 kHz")
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }
}

struct OutputSpectrumFeatureGroup<Content: View>: View {
    @ObservedObject var monitor: OutputSpectrumMonitor
    let separateGraph: Bool
    @ViewBuilder var content: ([Double]) -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content(monitor.state == .running ? monitor.bins : [])
            OutputSpectrumControls(monitor: monitor, separateGraph: separateGraph)
        }
    }
}
