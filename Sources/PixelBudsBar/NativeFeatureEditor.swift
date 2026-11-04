import SwiftUI
import HeadphoneCore

struct NativeFeatureEditor: View {
    let descriptor: FeatureDescriptor
    let state: FeatureState?
    var connected: Bool
    var dependencyBlock: String? = nil
    var spectrum: [Double] = []
    var write: (FeatureValue) -> Void
    @State private var number: Double?

    private var enabled: Bool { dependencyBlock == nil && connected && descriptor.verification != .unsupported && descriptor.access != .readOnly && state?.availability == .ready }
    private var value: FeatureValue? { state?.value }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            editor
            if let summary = CommonFeatureDescriptions.summary(for: descriptor) {
                Text(summary).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let dependencyBlock { Text(dependencyBlock).font(.caption).foregroundStyle(.secondary) }
            else if case .blocked(let reason) = state?.availability { Text(reason).font(.caption).foregroundStyle(.secondary) }
            else if case .failed(let reason) = state?.availability { Text(reason).font(.caption).foregroundStyle(.orange) }
            else if state == nil || state?.availability == .loading {
                HStack { ProgressView().controlSize(.small); Text("Loading…").foregroundStyle(.secondary) }
            }
        }
        .disabled(!enabled)
        .onChange(of: state?.value) { _, _ in number = nil }
        .onChange(of: state?.availability) { _, _ in number = nil }
        .onChange(of: connected) { _, _ in number = nil }
        .onChange(of: enabled) { _, _ in number = nil }
    }
    @ViewBuilder private var editor: some View {
        switch descriptor.editor {
        case .toggle:
            Toggle(descriptor.name, isOn: Binding(get: {
                if case .boolean(let v) = value { return v }; return false
            }, set: { write(.boolean($0)) }))
            .accessibilityValue(value == nil ? "Unknown" : "")
        case .choice:
            Picker(descriptor.name, selection: Binding(get: {
                if case .choice(let v) = value { return v }; return ""
            }, set: { write(.choice($0)) })) {
                if value == nil { Text("Unknown").tag("") }
                ForEach(descriptor.choices, id: \.id) { Text($0.name).tag($0.id) }
            }
        case .multipleChoice:
            ForEach(descriptor.choices, id: \.id) { choice in
                let selected = choices
                Toggle(choice.name, isOn: Binding(get: { selected.contains(choice.id) }, set: { enabled in
                    var next = selected
                    if enabled { next.insert(choice.id) } else { next.remove(choice.id) }
                    if next.count >= (descriptor.minimumSelections ?? 0) { write(.choices(next.sorted())) }
                }))
                .disabled(selected.contains(choice.id) && selected.count <= (descriptor.minimumSelections ?? 0))
            }
        case .number:
            if let range = descriptor.range {
                let current = number ?? numericValue
                HStack {
                    Text(descriptor.name)
                    Slider(value: Binding(get: { current }, set: { number = $0 }),
                           in: range.minimum...range.maximum, step: range.step,
                           onEditingChanged: { editing in
                               if !editing, let number { write(.number(number)); self.number = nil }
                           })
                        .accessibilityLabel(descriptor.name)
                    Text(current.formatted(.number.precision(.fractionLength(0...1)))) + Text(range.unit.map { " " + $0 } ?? "")
                }
            }
        case .equalizer:
            if !descriptor.choices.isEmpty {
                Picker("Preset", selection: Binding(get: { EqualizerPresentation.preset(value, choices: descriptor.choices) },
                    set: { if !$0.isEmpty { write(.choice($0)) } })) {
                    if case .equalizer = value { Text("Custom").tag("") }
                    else if EqualizerPresentation.preset(value, choices: descriptor.choices).isEmpty { Text("Unknown").tag("") }
                    ForEach(descriptor.choices, id: \.id) { Text($0.name).tag($0.id) }
                }
            }
            if !descriptor.eqBands.isEmpty {
                EqualizerGraph(bands: descriptor.eqBands, gains: equalizerValue, spectrum: spectrum,
                    enabled: enabled && descriptor.eqBands.allSatisfy { equalizerValue[$0.id]?.isFinite == true }) {
                    write(.equalizer($0))
                }
            }
        case .assignments:
            ForEach(descriptor.gestures, id: \.id) { gesture in
                Picker(gesture.name, selection: Binding(get: { assignments[gesture.id] ?? "" }, set: { action in
                    var next = assignments; next[gesture.id] = action; write(.assignments(next))
                })) {
                    if let current = assignments[gesture.id], !gesture.actions.contains(where: { $0.id == current }) {
                        Text("Current firmware action").tag(current).disabled(true)
                    } else if assignments[gesture.id] == nil { Text("Unknown").tag("") }
                    ForEach(gesture.actions, id: \.id) { Text($0.name).tag($0.id) }
                }
            }
        case .text:
            if case .text(let text) = value { Text(text).textSelection(.enabled) }
            else { Text("Unknown").foregroundStyle(.secondary) }
        case .action: EmptyView()
        }
    }
    private var choices: Set<String> { if case .choices(let ids) = value { return Set(ids) }; return [] }
    private var numericValue: Double { if case .number(let n) = value { return n }; return descriptor.range?.minimum ?? 0 }
    private var equalizerValue: [String: Double] { if case .equalizer(let gains) = value { return gains }; return [:] }
    private var assignments: [String: String] { if case .assignments(let assignments) = value { return assignments }; return [:] }
}

/// Dependencies use only neutral capabilities and live state, including provider-specific IDs.
enum NativeFeatureDependencies {
    static func blockingReason(for descriptor: FeatureDescriptor, snapshot: DeviceSnapshot) -> String? {
        for id in descriptor.requiresFeatures {
            guard let dependency = snapshot.profile.features.first(where: { $0.id == id }), dependency.verification != .unsupported,
                  let state = snapshot.features.first(where: { $0.id == id }), state.availability == .ready,
                  state.value != nil, state.value != .boolean(false) else {
                let name = snapshot.profile.features.first(where: { $0.id == id })?.name ?? id
                return "Requires \(name)."
            }
        }
        return nil
    }
}
