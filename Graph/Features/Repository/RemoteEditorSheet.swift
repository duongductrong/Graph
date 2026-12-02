import SwiftUI

/// Sheet for adding a new Git remote or editing an existing remote's name and fetch/push URLs.
struct RemoteEditorSheet: View {
    @Bindable var store: RepositoryStore
    let mode: RemoteEditorMode

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var fetchURL: String
    @State private var useSeparatePushURL: Bool
    @State private var pushURL: String
    @State private var fetchAfterAdding = true
    @State private var isSaving = false
    @State private var statusText = "Saving…"
    @State private var errorMessage: String?

    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case name, fetchURL, pushURL
    }

    init(store: RepositoryStore, mode: RemoteEditorMode) {
        self.store = store
        self.mode = mode
        switch mode {
        case .add(let suggestedName):
            _name = State(initialValue: suggestedName)
            _fetchURL = State(initialValue: "")
            _useSeparatePushURL = State(initialValue: false)
            _pushURL = State(initialValue: "")
        case .edit(let remote):
            _name = State(initialValue: remote.name)
            _fetchURL = State(initialValue: remote.fetchURL)
            _useSeparatePushURL = State(initialValue: remote.hasDistinctPushURL)
            _pushURL = State(initialValue: remote.hasDistinctPushURL ? remote.pushURL : "")
        }
    }

    private var isEditing: Bool {
        if case .edit = mode { true } else { false }
    }

    private var originalRemote: GitRemote? {
        if case .edit(let remote) = mode { remote } else { nil }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedFetchURL: String { fetchURL.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedPushURL: String { pushURL.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var validationError: String? {
        if !trimmedName.isEmpty, trimmedName.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            return "Remote name cannot contain spaces."
        }
        if !trimmedName.isEmpty {
            let collides = store.remotes.contains { existing in
                existing.name == trimmedName && existing.name != originalRemote?.name
            }
            if collides {
                return "A remote named “\(trimmedName)” already exists."
            }
        }
        return nil
    }

    private var hasChanges: Bool {
        guard let original = originalRemote else { return true }
        let effectivePush = useSeparatePushURL ? trimmedPushURL : trimmedFetchURL
        return trimmedName != original.name
            || trimmedFetchURL != original.fetchURL
            || effectivePush != original.pushURL
    }

    private var canSubmit: Bool {
        guard !isSaving, validationError == nil else { return false }
        guard !trimmedName.isEmpty, !trimmedFetchURL.isEmpty else { return false }
        if useSeparatePushURL, trimmedPushURL.isEmpty { return false }
        return hasChanges
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.huge) {
            Text(isEditing ? "Edit Remote" : "Add Remote")
                .appFont(.title, .semibold)

            VStack(alignment: .leading, spacing: Spacing.xl) {
                fieldBlock("Remote Name") {
                    TextField(isEditing ? "origin" : "upstream", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .appFont(.control)
                        .focused($focusedField, equals: .name)
                        .onSubmit { if canSubmit { performSave() } }
                }

                fieldBlock(isEditing ? "Fetch URL" : "URL") {
                    TextField("https://github.com/owner/repo.git", text: $fetchURL)
                        .textFieldStyle(.roundedBorder)
                        .appFont(.control)
                        .focused($focusedField, equals: .fetchURL)
                        .onSubmit { if canSubmit { performSave() } }
                }

                if isEditing {
                    Toggle("Use a different push URL", isOn: $useSeparatePushURL)
                        .appFont(.control)

                    if useSeparatePushURL {
                        fieldBlock("Push URL") {
                            TextField("git@github.com:owner/repo.git", text: $pushURL)
                                .textFieldStyle(.roundedBorder)
                                .appFont(.control)
                                .focused($focusedField, equals: .pushURL)
                                .onSubmit { if canSubmit { performSave() } }
                        }
                    }
                } else {
                    Toggle("Fetch from remote after adding", isOn: $fetchAfterAdding)
                        .appFont(.control)
                }
            }

            if let message = errorMessage ?? validationError {
                Text(message)
                    .appFont(.detail)
                    .foregroundStyle(Palette.critical)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if isSaving {
                    HStack(spacing: Spacing.s) {
                        ProgressView().controlSize(.small)
                        Text(statusText)
                            .appFont(.control)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                GlassGroup(spacing: Spacing.m) {
                    HStack(spacing: Spacing.m) {
                        Button("Cancel") { dismiss() }
                            .glassButtonStyle()
                            .keyboardShortcut(.cancelAction)
                            .disabled(isSaving)
                            .pointingHandCursor(!isSaving)

                        Button(isEditing ? "Save" : "Add", action: performSave)
                            .glassButtonStyle(prominent: true)
                            .keyboardShortcut(.defaultAction)
                            .disabled(!canSubmit)
                            .pointingHandCursor(canSubmit)
                    }
                }
            }
        }
        .padding(Spacing.huge + Spacing.xs)
        .frame(width: 460)
        .onAppear {
            if isEditing || !trimmedName.isEmpty {
                focusedField = .fetchURL
            } else {
                focusedField = .name
            }
        }
    }

    private func fieldBlock<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
                .appFont(.caption, .semibold)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func performSave() {
        guard canSubmit else { return }
        errorMessage = nil
        isSaving = true

        let targetName = trimmedName
        let targetFetch = trimmedFetchURL
        let targetPush: String? = useSeparatePushURL ? trimmedPushURL : nil
        let shouldFetch = fetchAfterAdding
        let repo = store.repo

        Task {
            switch mode {
            case .add:
                statusText = "Adding remote…"
                do {
                    try await repo.addRemote(name: targetName, url: targetFetch)
                } catch {
                    isSaving = false
                    errorMessage = error.localizedDescription
                    return
                }

                var fetchError: Error?
                if shouldFetch {
                    statusText = "Fetching \(targetName)…"
                    do {
                        try await repo.fetch(remote: targetName)
                    } catch {
                        fetchError = error
                    }
                }

                await store.reload()
                isSaving = false
                dismiss()
                if let fetchError {
                    store.toast = Toast(kind: .info, message: "Added \(targetName), but fetch failed: \(fetchError.localizedDescription)")
                } else {
                    store.toast = Toast(kind: .success, message: "Added remote \(targetName)")
                }

            case .edit(let original):
                statusText = "Updating remote…"
                var renamed = false
                do {
                    if targetName != original.name {
                        try await repo.renameRemote(original.name, to: targetName)
                        renamed = true
                    }
                    try await repo.setRemoteURL(name: targetName, fetchURL: targetFetch, pushURL: targetPush)
                    await store.reload()
                    isSaving = false
                    dismiss()
                    store.toast = Toast(kind: .success, message: "Updated remote \(targetName)")
                } catch {
                    if renamed { await store.reload() }
                    isSaving = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
