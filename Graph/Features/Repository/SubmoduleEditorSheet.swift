import SwiftUI

/// Sheet for adding a new Git submodule or editing an existing submodule's URL and tracking branch.
struct SubmoduleEditorSheet: View {
    @Bindable var store: RepositoryStore
    let mode: SubmoduleEditorMode

    @Environment(\.dismiss) private var dismiss

    @State private var remoteURL: String
    @State private var relativePath: String
    @State private var pathEditedManually: Bool
    @State private var branch: String
    @State private var syncImmediately = true
    @State private var isSaving = false
    @State private var progress: CloneProgress?
    @State private var errorMessage: String?
    @State private var existingFolderConflict = false
    @State private var activeTask: Task<Void, Never>?
    @State private var askScope = AskpassScope.sheet(UUID())
    @FocusState private var urlFocused: Bool

    init(store: RepositoryStore, mode: SubmoduleEditorMode) {
        self.store = store
        self.mode = mode
        switch mode {
        case .add:
            _remoteURL = State(initialValue: "")
            _relativePath = State(initialValue: "")
            _pathEditedManually = State(initialValue: false)
            _branch = State(initialValue: "")
        case .edit(let sub):
            _remoteURL = State(initialValue: sub.url)
            _relativePath = State(initialValue: sub.path)
            _pathEditedManually = State(initialValue: true)
            _branch = State(initialValue: sub.branch ?? "")
        }
    }

    private var editingSubmodule: GitSubmodule? {
        if case .edit(let sub) = mode { sub } else { nil }
    }

    private var trimmedURL: String { remoteURL.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedPath: String {
        relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
    private var trimmedBranch: String { branch.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var destinationURL: URL { store.repo.url.appendingPathComponent(trimmedPath) }

    private var validationError: String? {
        guard editingSubmodule == nil else { return nil }
        guard !trimmedPath.isEmpty else { return nil }
        let raw = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("/") {
            return "Path must be relative to the repository root."
        }
        let segments = trimmedPath.split(separator: "/")
        if segments.contains("..") || segments.contains(".") {
            return "Path cannot contain “.” or “..” segments."
        }
        if store.submodules.contains(where: { $0.path == trimmedPath }) {
            return "A submodule already exists at “\(trimmedPath)”."
        }
        if existingFolderConflict {
            return "A non-empty folder or file already exists at “\(trimmedPath)”."
        }
        return nil
    }

    private var canSubmit: Bool {
        guard !isSaving, !trimmedURL.isEmpty else { return false }
        if editingSubmodule != nil {
            return true
        }
        return !trimmedPath.isEmpty && validationError == nil
    }

    var body: some View {
        SheetScaffold(
            title: editingSubmodule != nil ? "Edit Submodule" : "Add Submodule",
            subtitle: editingSubmodule?.path,
            cancelTitle: isSaving && editingSubmodule == nil ? "Stop" : "Cancel",
            confirmTitle: editingSubmodule != nil ? "Save" : "Add Submodule",
            canConfirm: canSubmit,
            isBusy: isSaving,
            onCancel: {
                if isSaving { activeTask?.cancel() }
                else { dismiss() }
            },
            onConfirm: submit
        ) {
            SheetField("Repository URL") {
                TextField("https://github.com/owner/repo.git", text: $remoteURL)
                    .textFieldStyle(.roundedBorder)
                    .appFont(.control)
                    .autocorrectionDisabled()
                    .focused($urlFocused)
                    .disabled(isSaving)
                    .onChange(of: remoteURL) { _, newValue in
                        guard editingSubmodule == nil, !pathEditedManually else { return }
                        relativePath = GitRepository.inferredRepositoryName(from: newValue)
                    }
                    .onSubmit { if canSubmit { submit() } }
            }

            if editingSubmodule == nil {
                SheetField("Path", hint: "Relative folder inside \(store.name), e.g. vendor/library.") {
                    TextField("vendor/library", text: $relativePath)
                        .textFieldStyle(.roundedBorder)
                        .appFont(.control)
                        .autocorrectionDisabled()
                        .disabled(isSaving)
                        .onChange(of: relativePath) { _, newValue in
                            let inferred = GitRepository.inferredRepositoryName(from: remoteURL)
                            pathEditedManually = !newValue.isEmpty && newValue != inferred
                        }
                        .onSubmit { if canSubmit { submit() } }
                }

                if !trimmedPath.isEmpty && validationError == nil {
                    SheetPathPreview(url: destinationURL)
                }
            }

            SheetField("Tracking Branch", hint: "Optional. Leave empty to track the remote's default branch.") {
                TextField("Default branch", text: $branch)
                    .textFieldStyle(.roundedBorder)
                    .appFont(.control)
                    .autocorrectionDisabled()
                    .disabled(isSaving)
                    .onSubmit { if canSubmit { submit() } }
            }

            if editingSubmodule != nil {
                Toggle("Sync URL to .git/config immediately", isOn: $syncImmediately)
                    .appFont(.control)
                    .disabled(isSaving)
            }

            if let validationError {
                SheetNotice(kind: .error, message: validationError)
            } else if let errorMessage {
                SheetNotice(kind: .error, message: errorMessage)
            }
        } accessory: {
            if isSaving {
                if editingSubmodule != nil {
                    SheetProgress(label: "Saving submodule…")
                } else {
                    SheetProgress(
                        label: progress.map { "\($0.phase) \(Int($0.fraction * 100))%" } ?? "Adding submodule…",
                        fraction: progress?.fraction
                    )
                }
            }
        }
        .onAppear { urlFocused = true }
        .onDisappear { activeTask?.cancel() }
        .task(id: trimmedPath) {
            guard editingSubmodule == nil, !trimmedPath.isEmpty else {
                existingFolderConflict = false
                return
            }
            let targetPath = destinationURL.path
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let conflicts = await Task.detached(priority: .utility) {
                FileManager.default.fileExists(atPath: targetPath)
                    && (try? FileManager.default.contentsOfDirectory(atPath: targetPath))?.isEmpty != true
            }.value
            guard !Task.isCancelled else { return }
            existingFolderConflict = conflicts
        }
        .askpassPrompts(askScope)
    }

    private func submit() {
        guard canSubmit else { return }
        errorMessage = nil
        isSaving = true
        progress = nil

        let urlString = trimmedURL
        let pathString = trimmedPath
        let branchString = trimmedBranch.isEmpty ? nil : trimmedBranch
        let scope = askScope

        if let sub = editingSubmodule {
            let sync = syncImmediately
            activeTask = Task {
                defer { isSaving = false }
                do {
                    try await store.editSubmodule(sub, url: urlString, branch: branchString, sync: sync)
                } catch is CancellationError {
                    errorMessage = nil
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        } else {
            let (updates, continuation) = AsyncStream.makeStream(of: CloneProgress.self, bufferingPolicy: .bufferingNewest(1))
            activeTask = Task {
                let display = Task { for await update in updates { progress = update } }
                defer {
                    continuation.finish()
                    display.cancel()
                    isSaving = false
                }
                do {
                    try await store.addSubmodule(url: urlString, path: pathString, branch: branchString, askScope: scope) {
                        continuation.yield($0)
                    }
                } catch is CancellationError {
                    errorMessage = nil
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
