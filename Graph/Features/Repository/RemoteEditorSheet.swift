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

    @State private var keyChoice = SSHKeyChoice.automatic
    @State private var savedKeyChoice = SSHKeyChoice.automatic
    @State private var access = AccessState.idle
    @State private var test: Task<Void, Never>?
    @State private var askScope = AskpassScope.sheet(UUID())
    @State private var didLoadKey = false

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

    private var transports: Set<String> {
        Set([trimmedFetchURL, useSeparatePushURL ? trimmedPushURL : ""].compactMap { RemoteURL($0) }
            .map { $0.transport == .ssh ? "SSH" : "HTTPS" })
    }

    private var customCommand: String? {
        if case .custom(let command) = savedKeyChoice { command } else { nil }
    }

    private var hasChanges: Bool {
        guard let original = originalRemote else { return true }
        let effectivePush = useSeparatePushURL ? trimmedPushURL : trimmedFetchURL
        return keyChoice != savedKeyChoice
            || trimmedName != original.name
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
        SheetScaffold(title: isEditing ? "Edit Remote" : "Add Remote",
                      canCancel: !isSaving,
                      confirmTitle: isEditing ? "Save" : "Add",
                      canConfirm: canSubmit,
                      isBusy: isSaving,
                      onCancel: { dismiss() },
                      onConfirm: performSave) {
            SheetField("Remote Name") {
                TextField(isEditing ? "origin" : "upstream", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .appFont(.control)
                    .focused($focusedField, equals: .name)
                    .onSubmit { if canSubmit { performSave() } }
            }

            SheetField(isEditing ? "Fetch URL" : "URL") {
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
                    SheetField("Push URL") {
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

            if transports.contains("SSH") {
                SheetField("SSH Key", hint: "Applies to every remote of this repository.") {
                    SSHKeyPicker(choice: $keyChoice, customCommand: customCommand)
                }
            }

            AccessStatusView(state: access, onCheckAgain: runTest)

            if let message = errorMessage ?? validationError {
                SheetNotice(kind: .error, message: message)
            }
        } accessory: {
            if isSaving {
                SheetProgress(label: statusText)
            } else if !transports.isEmpty {
                TestConnectionButton(isTesting: access == .checking, action: runTest)
            }
        }
        .task {
            // A sign-in question can set this sheet aside and bring it back, which runs this again.
            guard !didLoadKey, let current = try? await store.repo.sshKeyChoice() else { return }
            didLoadKey = true
            keyChoice = current
            savedKeyChoice = current
        }
        .onChange(of: [trimmedFetchURL, trimmedPushURL, "\(useSeparatePushURL)"]) { resetTest() }
        .onChange(of: keyChoice) { resetTest() }
        .onDisappear { test?.cancel() }
        .askpassPrompts(askScope)
        .onAppear {
            if isEditing || !trimmedName.isEmpty {
                focusedField = .fetchURL
            } else {
                focusedField = .name
            }
        }
    }

    private func resetTest() {
        test?.cancel()
        access = .idle
    }

    /// Checks the fetch URL, then the push URL when it differs, without saving anything.
    private func runTest() {
        resetTest()
        let urls = [trimmedFetchURL] + (useSeparatePushURL && !trimmedPushURL.isEmpty ? [trimmedPushURL] : [])
        let repo = store.repo, choice = keyChoice, scope = askScope
        access = .checking
        test = Task {
            var last: AccessState?
            for url in urls {
                last = await AccessState.asking(scope: scope, url: url) { try await repo.checkAccess(url: url, using: choice) }
                if last != .accessible { break }
            }
            if let last { access = last }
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
        let newKeyChoice: SSHKeyChoice? = keyChoice != savedKeyChoice ? keyChoice : nil
        resetTest()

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

                var keyError: Error?
                if let newKeyChoice {
                    do { try await repo.setSSHKeyChoice(newKeyChoice) } catch { keyError = error }
                }

                await store.reload()
                isSaving = false
                dismiss()
                if let keyError {
                    store.show(keyError, prefix: "Added \(targetName), but the SSH key wasn't saved.")
                } else if shouldFetch {
                    // After closing, so a slow remote doesn't hold the sheet and a failure can offer a fix.
                    await store.fetch(remote: targetName, failurePrefix: "Added \(targetName), but fetch failed.")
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
                    if let newKeyChoice { try await repo.setSSHKeyChoice(newKeyChoice) }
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
