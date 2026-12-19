import SwiftUI

struct CommitIdentitySheet: View {
    let repository: URL?

    @Environment(\.dismiss) private var dismiss
    @State private var configuration: CommitIdentitySettings.Configuration?
    @State private var original: [CommitIdentitySettings.Field: String] = [:]
    @State private var draft: [CommitIdentitySettings.Field: String] = [:]
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var settings: CommitIdentitySettings { CommitIdentitySettings(repository: repository) }
    private var changes: [CommitIdentitySettings.Field] {
        CommitIdentitySettings.Field.allCases.filter { draft[$0] != original[$0] }
    }

    private var valid: Bool {
        changes.allSatisfy { field in
            guard let value = draft[field] else { return true }
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && value.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "<>"))) == nil
        }
    }

    var body: some View {
        SheetScaffold(title: repository.map { "Commit Identity · \($0.lastPathComponent)" } ?? "Global Commit Identity",
                      subtitle: repository?.abbreviatedPath, canCancel: !isSaving,
                      confirmTitle: repository == nil ? "Save Global Identity" : "Save Repository Identity",
                      canConfirm: !isSaving && valid && !changes.isEmpty,
                      isBusy: isSaving, onCancel: { dismiss() }, onConfirm: { Task { await save() } }) {
            if let configuration {
                SheetHint(repository == nil
                          ? "These defaults also apply to Terminal and other Git clients. Clear a field to remove its global setting."
                          : "Set only the fields this repository should override. Leave a field empty to inherit its Git setting.")
                ForEach(CommitIdentitySettings.Field.allCases, id: \.self) { field in
                    let effective = configuration.effective[field.rawValue]
                    SheetField(field.title, hint: effective.map { "\(field.rawValue) = \($0.value) · \($0.scope) · \($0.origin)" }) {
                        TextField(field.title, text: Binding(
                            get: { draft[field] ?? "" },
                            set: { draft[field] = $0.isEmpty ? nil : $0 }
                        ), prompt: Text(repository == nil ? "Unset" : "Inherit"))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(field.title)
                    }
                }
                let advanced = configuration.effective.keys.filter { !$0.hasPrefix("user.") }.sorted()
                ForEach(advanced, id: \.self) { key in
                    if let setting = configuration.effective[key] {
                        SheetHint("\(key) = \(setting.value) · \(setting.scope) · \(setting.origin)")
                    }
                }
                if !configuration.environmentKeys.isEmpty {
                    SheetHint("Git also reads \(configuration.environmentKeys.joined(separator: ", ")) from the environment.")
                }
                if !valid { SheetHint("Enter a single line without angle brackets for each value.") }
            } else if errorMessage == nil {
                SheetProgress(label: "Reading Git identity…")
            }
            if let errorMessage {
                SheetNotice(kind: .error, message: errorMessage)
                if configuration == nil {
                    Button("Retry") { Task { await load() } }
                }
            }
        } accessory: {
            if repository != nil {
                Button("Use Inherited Identity") { draft.removeAll() }
                    .disabled(isSaving || draft.isEmpty)
            }
        }
        .disabled(isSaving)
        .task { await load() }
    }

    private func load() async {
        do {
            let config = try await settings.configuration()
            guard !Task.isCancelled else { return }
            configuration = config
            original = config.direct
            draft = original
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() async {
        guard !isSaving, valid, !changes.isEmpty else { return }
        isSaving = true
        defer { isSaving = false }
        var saved: [String] = []
        for field in changes {
            do {
                let value = draft[field]?.trimmingCharacters(in: .whitespacesAndNewlines)
                try await settings.set(field, to: value)
                draft[field] = value
                original[field] = value
                saved.append(field.title)
            } catch {
                let prefix = saved.isEmpty ? "" : "Saved \(saved.joined(separator: ", ")). "
                errorMessage = "\(prefix)Couldn’t save \(field.title.lowercased()). \(error.localizedDescription)"
                if !saved.isEmpty {
                    NotificationCenter.default.post(name: .commitIdentityChanged, object: nil)
                }
                return
            }
        }
        NotificationCenter.default.post(name: .commitIdentityChanged, object: nil)
        dismiss()
    }
}
