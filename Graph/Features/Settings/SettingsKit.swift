import SwiftUI

// Building blocks shared by the Settings panes. Panes are native grouped forms; these only add what a form
// lacks: a second explanatory line, a choice made by picture, and a way back to the defaults.

/// A control's title with one plain sentence on what it changes.
struct SettingLabel: View {
    let title: String
    let detail: String

    init(_ title: String, detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(title)
            Text(detail)
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One option of a `ChoiceTiles` row.
struct Choice<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    let symbol: String

    var id: Value { value }
}

/// Side-by-side tiles for a short list of options that are easier to recognise than to read.
struct ChoiceTiles<Value: Hashable>: View {
    let title: String
    let choices: [Choice<Value>]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: Spacing.m) {
            ForEach(choices) { choice in
                tile(choice)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func tile(_ choice: Choice<Value>) -> some View {
        let isSelected = choice.value == selection
        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
        return Button {
            selection = choice.value
        } label: {
            VStack(spacing: Spacing.m) {
                Image(systemName: choice.symbol)
                    .appFont(.title)
                    .foregroundStyle(isSelected ? Palette.accent : Color.secondary)
                Text(choice.title)
                    .appFont(.control, isSelected ? .semibold : .regular)
            }
            .frame(maxWidth: .infinity, minHeight: Sizing.choiceTileHeight)
            .background(isSelected ? Palette.accent.opacity(0.12) : Color.primary.opacity(0.04), in: shape)
            .overlay(shape.strokeBorder(isSelected ? Palette.accent : Color.primary.opacity(0.1),
                                        lineWidth: isSelected ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The last row of a pane: puts that pane's options back as they came.
struct RestoreDefaultsSection: View {
    let isDefault: Bool
    let restore: () -> Void

    var body: some View {
        Section {
            HStack {
                Spacer(minLength: 0)
                Button("Restore Defaults", action: restore)
                    .glassButtonStyle()
                    .disabled(isDefault)
            }
        }
    }
}

extension Bundle {
    /// The version and build number, as in `1.0.0 (1)`.
    var versionLabel: String {
        let short = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}

extension View {
    /// The shared look of a pane inside the Settings split view detail column.
    func settingsPane() -> some View {
        formStyle(.grouped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
