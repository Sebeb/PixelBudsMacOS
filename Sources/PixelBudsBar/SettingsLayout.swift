import SwiftUI

/// Explicit rows avoid the outlines added by macOS grouped Forms.
@resultBuilder
enum SettingsRows {
    static func buildExpression<V: View>(_ view: V) -> [AnyView] { [AnyView(view)] }
    static func buildBlock(_ rows: [AnyView]...) -> [AnyView] { rows.flatMap { $0 } }
    static func buildOptional(_ rows: [AnyView]?) -> [AnyView] { rows ?? [] }
    static func buildEither(first rows: [AnyView]) -> [AnyView] { rows }
    static func buildEither(second rows: [AnyView]) -> [AnyView] { rows }
    static func buildArray(_ rows: [[AnyView]]) -> [AnyView] { rows.flatMap { $0 } }
}

struct SettingsSection: View {
    private let title: LocalizedStringKey?
    private let rows: [AnyView]

    init(_ title: LocalizedStringKey? = nil, @SettingsRows content: () -> [AnyView]) {
        self.title = title
        rows = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title).font(.headline).padding(.leading, 12)
            }
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    if index > 0 {
                        Divider().overlay(Color.primary.opacity(0.025)).padding(.horizontal, 12)
                    }
                    rows[index]
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                }
            }
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        }
        .toggleStyle(SettingsToggleStyle())
        .controlSize(.small)
    }
}

private struct SettingsToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) {
            configuration.label.frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
    }
}

struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Keep native menu behavior while giving the row its own leading label.
struct SettingsPicker<Selection: Hashable, Content: View>: View {
    let title: LocalizedStringKey
    @Binding var selection: Selection
    let content: Content

    init(_ title: LocalizedStringKey, selection: Binding<Selection>, @ViewBuilder content: () -> Content) {
        self.title = title
        _selection = selection
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer(minLength: 8)
            Picker(title, selection: $selection) { content }
                .labelsHidden()
                .pickerStyle(.menu)
                .buttonStyle(.borderless)
                .controlSize(.regular)
                .fixedSize()
                .accessibilityLabel(Text(title))
        }
        .font(.body)
    }
}
