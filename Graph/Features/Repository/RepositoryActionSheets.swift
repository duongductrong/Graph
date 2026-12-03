import SwiftUI

/// Sheet for cloning a remote Git repository into a chosen local folder.
struct CloneRepositorySheet: View {
    let defaultParentDirectory: URL
    let onComplete: (URL) -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var remoteURL = ""
    @State private var parentDirectory: URL
    @State private var folderName = ""
    @State private var folderNameEditedManually = false
    @State private var isCloning = false
    @State private var errorMessage: String?
    @State private var progress: CloneProgress?
    @State private var cloneTask: Task<Void, Never>?
    @State private var keyChoice = SSHKeyChoice.automatic
    @State private var access = AccessState.idle
    @State private var checkAttempt = 0
    @State private var credentialNote: String?
    @State private var isStoringCredential = false
    @FocusState private var urlFocused: Bool

    init(defaultParentDirectory: URL, onComplete: @escaping (URL) -> Void) {
        self.defaultParentDirectory = defaultParentDirectory
        self.onComplete = onComplete
        _parentDirectory = State(initialValue: defaultParentDirectory)
    }

    private var trimmedURL: String { remoteURL.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedFolderName: String { folderName.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var destinationURL: URL { parentDirectory.appendingPathComponent(trimmedFolderName) }

    private var canClone: Bool {
        !trimmedURL.isEmpty && !trimmedFolderName.isEmpty && !isCloning && !isStoringCredential
    }

    private var remote: RemoteURL? { RemoteURL(trimmedURL) }
    private var sshKey: String? {
        guard remote?.transport == .ssh, case .key(let path) = keyChoice else { return nil }
        return path
    }

    /// Restarts the access check when anything that decides its answer changes.
    private struct CheckID: Hashable {
        let url: String
        let key: String?
        let attempt: Int
    }

    private func checkAccess() async {
        access = .idle
        guard remote != nil, !isCloning else { return }
        // Wait for a pause in typing: every check opens a connection.
        guard (try? await Task.sleep(for: .milliseconds(800))) != nil else { return }
        access = .checking
        let url = trimmedURL
        let command = sshKey.map(SSHKey.command(for:))
        if let result = await AccessState.run(url: url, { try await GitRepository.checkAccess(url: url, sshCommand: command) }) {
            access = result
        }
    }

    var body: some View {
        SheetScaffold(title: "Clone Repository",
                      cancelTitle: isCloning ? "Stop" : "Cancel",
                      confirmTitle: "Clone",
                      canConfirm: canClone,
                      isBusy: isCloning,
                      onCancel: { if isCloning { cloneTask?.cancel() } else { dismiss() } },
                      onConfirm: performClone) {
            SheetField("Repository URL") {
                TextField("https://github.com/owner/repo.git", text: $remoteURL)
                    .textFieldStyle(.roundedBorder)
                    .appFont(.control)
                    .focused($urlFocused)
                    .onChange(of: remoteURL) { _, newValue in
                        guard !folderNameEditedManually else { return }
                        folderName = GitRepository.inferredRepositoryName(from: newValue)
                    }
                    .onSubmit { if canClone { performClone() } }
            }

            if let credential = EmbeddedCredential(trimmedURL) {
                SheetNotice(kind: .warning, message: "This URL contains a token. Cloning it as is saves the token in plain text in .git/config.") {
                    Button("Move Token to Credential Helper") { store(credential) }
                        .glassButtonStyle()
                        .disabled(isStoringCredential || isCloning)
                        .pointingHandCursor()
                }
            }
            if let credentialNote {
                SheetNotice(kind: .info, message: credentialNote)
            }

            if remote?.transport == .ssh {
                SheetField("SSH Key") {
                    SSHKeyPicker(choice: $keyChoice)
                        .disabled(isCloning)
                }
            }

            if remote != nil, !isCloning {
                AccessStatusView(state: access) { checkAttempt += 1 }
            }

            SheetField("Destination") {
                SheetFolderField(url: parentDirectory, isDisabled: isCloning) {
                    if let chosen = appState.chooseParentFolder(
                        prompt: "Select",
                        message: "Choose a parent folder for the cloned repository",
                        initialDirectory: parentDirectory
                    ) {
                        parentDirectory = chosen
                    }
                }
            }

            SheetField("Folder Name") {
                TextField("Repository folder name", text: $folderName)
                    .textFieldStyle(.roundedBorder)
                    .appFont(.control)
                    .onChange(of: folderName) { _, newValue in
                        let inferred = GitRepository.inferredRepositoryName(from: remoteURL)
                        folderNameEditedManually = !newValue.isEmpty && newValue != inferred
                    }
                    .onSubmit { if canClone { performClone() } }
            }

            if !trimmedFolderName.isEmpty {
                SheetPathPreview(url: destinationURL)
            }

            // The access check already shows the same failure, with its fix.
            if let errorMessage, !isShownByAccessCheck(errorMessage) {
                SheetNotice(kind: .error, message: errorMessage)
            }
        } accessory: {
            if isCloning {
                SheetProgress(label: progress.map { "\($0.phase) \(Int($0.fraction * 100))%" } ?? "Connecting…",
                              fraction: progress?.fraction)
            }
        }
        .onAppear { urlFocused = true }
        .onDisappear { cloneTask?.cancel() }
        .task(id: CheckID(url: trimmedURL, key: sshKey, attempt: checkAttempt)) { await checkAccess() }
        .onChange(of: trimmedURL) {
            errorMessage = nil
            credentialNote = nil
        }
    }

    private func isShownByAccessCheck(_ message: String) -> Bool {
        if case .failed(message, _) = access { true } else { false }
    }

    private func store(_ credential: EmbeddedCredential) {
        isStoringCredential = true
        credentialNote = nil
        Task {
            defer { isStoringCredential = false }
            do {
                if try await credential.store() {
                    remoteURL = credential.cleanURL
                    // After the URL change above has cleared the previous note.
                    await Task.yield()
                    credentialNote = "Token saved by your git credential helper and removed from the URL."
                } else {
                    credentialNote = "Your credential helper didn't keep the token, so the URL is unchanged."
                }
            } catch {
                credentialNote = "Couldn't save the token: \(error.localizedDescription)"
            }
        }
    }

    private func performClone() {
        guard canClone else { return }
        errorMessage = nil
        isCloning = true
        progress = nil
        let target = destinationURL
        let urlString = trimmedURL
        let key = sshKey
        let (updates, continuation) = AsyncStream.makeStream(of: CloneProgress.self, bufferingPolicy: .bufferingNewest(1))
        cloneTask = Task {
            let display = Task { for await update in updates { progress = update } }
            defer {
                continuation.finish()
                display.cancel()
                isCloning = false
            }
            do {
                let repo = try await GitRepository.clone(remoteURL: urlString, to: target, sshKey: key) {
                    continuation.yield($0)
                }
                dismiss()
                onComplete(repo.url)
            } catch is CancellationError {
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
                checkAttempt += 1
            }
        }
    }
}

/// Sheet for initializing a new local Git repository.
struct CreateRepositorySheet: View {
    let defaultParentDirectory: URL
    let onComplete: (URL) -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var parentDirectory: URL
    @State private var initialBranch = "main"
    @State private var createReadme = true
    @State private var isCreating = false
    @State private var errorMessage: String?
    @FocusState private var nameFocused: Bool

    init(defaultParentDirectory: URL, onComplete: @escaping (URL) -> Void) {
        self.defaultParentDirectory = defaultParentDirectory
        self.onComplete = onComplete
        _parentDirectory = State(initialValue: defaultParentDirectory)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var destinationURL: URL { parentDirectory.appendingPathComponent(trimmedName) }
    private var canCreate: Bool { !trimmedName.isEmpty && !isCreating }

    var body: some View {
        SheetScaffold(title: "Create New Repository",
                      canCancel: !isCreating,
                      confirmTitle: "Create",
                      canConfirm: canCreate,
                      isBusy: isCreating,
                      onCancel: { dismiss() },
                      onConfirm: performCreate) {
            SheetField("Repository Name") {
                TextField("my-project", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .appFont(.control)
                    .focused($nameFocused)
                    .onSubmit { if canCreate { performCreate() } }
            }

            SheetField("Destination") {
                SheetFolderField(url: parentDirectory, isDisabled: isCreating) {
                    if let chosen = appState.chooseParentFolder(
                        prompt: "Select",
                        message: "Choose a parent folder for the new repository",
                        initialDirectory: parentDirectory
                    ) {
                        parentDirectory = chosen
                    }
                }
            }

            SheetField("Initial Branch") {
                TextField("main", text: $initialBranch)
                    .textFieldStyle(.roundedBorder)
                    .appFont(.control)
            }

            Toggle("Initialize with README.md", isOn: $createReadme)
                .appFont(.control)

            if !trimmedName.isEmpty {
                SheetPathPreview(url: destinationURL)
            }

            if let errorMessage {
                SheetNotice(kind: .error, message: errorMessage)
            }
        } accessory: {
            if isCreating { SheetProgress(label: "Creating…") }
        }
        .onAppear { nameFocused = true }
    }

    private func performCreate() {
        guard canCreate else { return }
        errorMessage = nil
        isCreating = true
        let target = destinationURL
        let branch = initialBranch
        let readme = createReadme
        Task {
            do {
                let repo = try await GitRepository.create(at: target, initialBranch: branch, createReadme: readme)
                isCreating = false
                dismiss()
                onComplete(repo.url)
            } catch {
                isCreating = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
