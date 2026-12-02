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
        !trimmedURL.isEmpty && !trimmedFolderName.isEmpty && !isCloning
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.huge) {
            Text("Clone Repository")
                .appFont(.title, .semibold)

            VStack(alignment: .leading, spacing: Spacing.xl) {
                fieldBlock("Repository URL") {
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

                fieldBlock("Destination") {
                    HStack(spacing: Spacing.m) {
                        Text(abbreviatedPath(parentDirectory))
                            .appFont(.control)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Spacing.m)
                            .padding(.vertical, Spacing.s)
                            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))

                        Button("Choose…") {
                            if let chosen = appState.chooseParentFolder(
                                prompt: "Select",
                                message: "Choose a parent folder for the cloned repository",
                                initialDirectory: parentDirectory
                            ) {
                                parentDirectory = chosen
                            }
                        }
                        .glassButtonStyle()
                        .pointingHandCursor(!isCloning)
                    }
                }

                fieldBlock("Folder Name") {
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
                    Text(abbreviatedPath(destinationURL))
                        .appFont(.label, design: .monospaced)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .appFont(.detail)
                    .foregroundStyle(Palette.critical)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if isCloning {
                    HStack(spacing: Spacing.s) {
                        ProgressView().controlSize(.small)
                        Text("Cloning…")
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
                            .disabled(isCloning)
                            .pointingHandCursor(!isCloning)

                        Button("Clone", action: performClone)
                            .glassButtonStyle(prominent: true)
                            .keyboardShortcut(.defaultAction)
                            .disabled(!canClone)
                            .pointingHandCursor(canClone)
                    }
                }
            }
        }
        .padding(Spacing.huge + Spacing.xs)
        .frame(width: 460)
        .onAppear { urlFocused = true }
    }

    private func fieldBlock<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
                .appFont(.caption, .semibold)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func abbreviatedPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private func performClone() {
        guard canClone else { return }
        errorMessage = nil
        isCloning = true
        let target = destinationURL
        let urlString = trimmedURL
        Task {
            do {
                let repo = try await GitRepository.clone(remoteURL: urlString, to: target)
                isCloning = false
                dismiss()
                onComplete(repo.url)
            } catch {
                isCloning = false
                errorMessage = error.localizedDescription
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
        VStack(alignment: .leading, spacing: Spacing.huge) {
            Text("Create New Repository")
                .appFont(.title, .semibold)

            VStack(alignment: .leading, spacing: Spacing.xl) {
                fieldBlock("Repository Name") {
                    TextField("my-project", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .appFont(.control)
                        .focused($nameFocused)
                        .onSubmit { if canCreate { performCreate() } }
                }

                fieldBlock("Destination") {
                    HStack(spacing: Spacing.m) {
                        Text(abbreviatedPath(parentDirectory))
                            .appFont(.control)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Spacing.m)
                            .padding(.vertical, Spacing.s)
                            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))

                        Button("Choose…") {
                            if let chosen = appState.chooseParentFolder(
                                prompt: "Select",
                                message: "Choose a parent folder for the new repository",
                                initialDirectory: parentDirectory
                            ) {
                                parentDirectory = chosen
                            }
                        }
                        .glassButtonStyle()
                        .pointingHandCursor(!isCreating)
                    }
                }

                fieldBlock("Initial Branch") {
                    TextField("main", text: $initialBranch)
                        .textFieldStyle(.roundedBorder)
                        .appFont(.control)
                }

                Toggle("Initialize with README.md", isOn: $createReadme)
                    .appFont(.control)

                if !trimmedName.isEmpty {
                    Text(abbreviatedPath(destinationURL))
                        .appFont(.label, design: .monospaced)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .appFont(.detail)
                    .foregroundStyle(Palette.critical)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if isCreating {
                    HStack(spacing: Spacing.s) {
                        ProgressView().controlSize(.small)
                        Text("Creating…")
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
                            .disabled(isCreating)
                            .pointingHandCursor(!isCreating)

                        Button("Create", action: performCreate)
                            .glassButtonStyle(prominent: true)
                            .keyboardShortcut(.defaultAction)
                            .disabled(!canCreate)
                            .pointingHandCursor(canCreate)
                    }
                }
            }
        }
        .padding(Spacing.huge + Spacing.xs)
        .frame(width: 440)
        .onAppear { nameFocused = true }
    }

    private func fieldBlock<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
                .appFont(.caption, .semibold)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func abbreviatedPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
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
