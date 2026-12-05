import SwiftUI

/// Compact Find-in-Diff bar placed at the top of `DiffBody` when `model.isFindPresented` is true.
struct DiffFindBar: View {
    @Bindable var model: DiffViewModel
    @FocusState private var fieldFocused: Bool

    var body: some View {
        HStack(spacing: Spacing.m) {
            HStack(spacing: Spacing.s) {
                Image(systemName: "magnifyingglass")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                TextField("Find in diff…", text: $model.findQuery)
                    .textFieldStyle(.plain)
                    .appFont(.control)
                    .focused($fieldFocused)
                    .onSubmit {
                        if NSEvent.modifierFlags.contains(.shift) {
                            model.previousMatch()
                        } else {
                            model.nextMatch()
                        }
                    }
                    .onKeyPress(.escape) {
                        model.closeFind()
                        return .handled
                    }
                if !model.findQuery.isEmpty {
                    Button { model.findQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .pointingHandCursor()
                    .help("Clear search")
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, 4)
            .frame(minWidth: 180, maxWidth: 280)
            .glassCapsule()

            Toggle(isOn: $model.findCaseSensitive) {
                Text("Aa").appFont(.caption, .semibold)
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .pointingHandCursor()
            .help("Match Case")

            Toggle(isOn: $model.findWholeWord) {
                Text("ab").appFont(.caption, .semibold).underline()
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .pointingHandCursor()
            .help("Whole Word")

            matchCountLabel

            ControlGroup {
                Button { model.previousMatch() } label: {
                    Image(systemName: "chevron.up")
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(model.findResult.isEmpty)
                .pointingHandCursor(!model.findResult.isEmpty)
                .help("Previous Match (⇧⌘G)")

                Button { model.nextMatch() } label: {
                    Image(systemName: "chevron.down")
                }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(model.findResult.isEmpty)
                .pointingHandCursor(!model.findResult.isEmpty)
                .help("Next Match (⌘G)")
            }
            .controlSize(.small)
            .fixedSize()

            Spacer(minLength: 0)

            Button { model.closeFind() } label: {
                Image(systemName: "xmark")
                    .appFont(.caption, .semibold)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .pointingHandCursor()
            .help("Close Find (Esc)")
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .background(Palette.surface)
        .onAppear { fieldFocused = true }
        .onChange(of: model.focusFindToken) { _, _ in fieldFocused = true }
    }

    @ViewBuilder
    private var matchCountLabel: some View {
        if model.findQuery.isEmpty {
            EmptyView()
        } else if model.findResult.isEmpty {
            Text("No matches")
                .appFont(.caption)
                .foregroundStyle(Palette.critical)
                .fixedSize()
        } else {
            Text("\(model.currentMatchIndex + 1) of \(model.findResult.count)")
                .appFont(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }
}
