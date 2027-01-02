import SwiftUI

/// Sheet for creating a worktree from an existing branch, a new branch or a commit. Also the
/// "Review in New Worktree" step for a remote branch, with everything filled in.
struct WorktreeEditorSheet: View {
    @Bindable var store: RepositoryStore
    let mode: WorktreeEditorMode

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    private enum Kind: String, CaseIterable, Identifiable {
        case existing = "Existing Branch"
        case new = "New Branch"
        case commit = "Commit"
        var id: String { rawValue }
    }

    @State private var kind: Kind
    @State private var existingBranch: String
    @State private var newBranch: String
    @State private var startPoint: String
    @State private var revision = "HEAD"
    @State private var parentDirectory: URL
    @State private var folderName = ""
    @State private var folderNameEdited = false
    @State private var openInTab = true
    @State private var isCreating = false
    @State private var errorMessage: String?
    @State private var existingFolderConflict = false

    init(store: RepositoryStore, mode: WorktreeEditorMode) {
        self.store = store
        self.mode = mode
        let free = store.sidebarRefs.freeBranches
        var kind = Kind.new
        var existing = free.first ?? ""
        var new = ""
        var start = store.status.branch ?? "HEAD"
        switch mode {
        case .create:
            break
        case .branch(let name):
            kind = .existing
            existing = name
        case .review(let ref):
            let local = RepositoryStore.localName(ofRemoteBranch: ref.name)
            start = ref.name
            if store.sidebarRefs.isFree(local) {
                kind = .existing
                existing = local
            } else if store.sidebarRefs.local(named: local) == nil {
                new = local
            }
            // Otherwise the local branch is checked out right here: leave the name for the user to choose.
        }
        _kind = State(initialValue: kind)
        _existingBranch = State(initialValue: existing)
        _newBranch = State(initialValue: new)
        _startPoint = State(initialValue: start)
        let main = URL(fileURLWithPath: store.mainWorktree?.path ?? store.repo.url.path)
        _parentDirectory = State(initialValue: main.deletingLastPathComponent())
    }

    private var reviewedRef: GitRef? {
        if case .review(let ref) = mode { ref } else { nil }
    }

    private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var source: GitRepository.WorktreeSource? {
        switch kind {
        case .existing:
            return existingBranch.isEmpty ? nil : .existingBranch(existingBranch)
        case .new:
            let name = trimmed(newBranch), start = trimmed(startPoint)
            guard !name.isEmpty, !start.isEmpty else { return nil }
            return .newBranch(name: name, start: start, track: start == reviewedRef?.name)
        case .commit:
            return trimmed(revision).isEmpty ? nil : .detached(trimmed(revision))
        }
    }

    /// The folder name suggested for what is being checked out: `<repository>-<branch or revision>`.
    private var suggestedFolderName: String {
        let label = switch kind {
        case .existing: existingBranch
        case .new: trimmed(newBranch)
        case .commit: trimmed(revision)
        }
        return Self.folderName(repository: store.mainWorktree?.name ?? store.name, label: label)
    }

    nonisolated static func folderName(repository: String, label: String) -> String {
        let safe = label.map { $0.isLetter || $0.isNumber || "._-".contains($0) ? $0 : "-" }
        return safe.isEmpty ? "" : "\(repository)-\(String(safe))"
    }

    private var effectiveFolderName: String { folderNameEdited ? trimmed(folderName) : suggestedFolderName }
    private var destination: URL { parentDirectory.appendingPathComponent(effectiveFolderName) }

    private var validationError: String? {
        if kind == .existing, !store.sidebarRefs.isFree(existingBranch) {
            return "Choose a local branch that is still available."
        }
        if kind == .new, store.sidebarRefs.local(named: trimmed(newBranch)) != nil {
            return "A branch named “\(trimmed(newBranch))” already exists."
        }
        if !effectiveFolderName.isEmpty, existingFolderConflict {
            return "The folder already exists and is not empty."
        }
        return nil
    }

    private var canSubmit: Bool {
        !isCreating && source != nil && !effectiveFolderName.isEmpty && validationError == nil
    }

    var body: some View {
        SheetScaffold(title: reviewedRef.map { "Review \($0.name)" } ?? "New Worktree",
                      canCancel: !isCreating,
                      confirmTitle: "Create",
                      canConfirm: canSubmit,
                      isBusy: isCreating,
                      onCancel: { dismiss() },
                      onConfirm: create) {
            Picker("Check out", selection: $kind) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .fillsWidth()
            .labelsHidden()

            switch kind {
            case .existing:
                SheetField("Branch") {
                    let branches = store.sidebarRefs.freeBranches
                    if branches.isEmpty {
                        Text("Every local branch is already checked out in a worktree.")
                            .appFont(.detail)
                            .foregroundStyle(.secondary)
                    } else {
                        if branches.count > RefNameList.menuLimit {
                            RefNameMenu(names: branches, selected: existingBranch, pick: { existingBranch = $0 }) {
                                HStack {
                                    Text(existingBranch.isEmpty ? "Select Branch…" : existingBranch)
                                        .lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down")
                                }
                                .appFont(.control)
                            }
                        } else {
                            Picker("Branch", selection: $existingBranch) {
                                ForEach(branches, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .fillsWidth()
                        }
                        if let note = existingBranchNote {
                            SheetHint(note)
                        }
                    }
                }
            case .new:
                SheetField("New Branch") { textField("feature/name", text: $newBranch) }
                SheetField("Starting From") { textField("Branch, tag or commit", text: $startPoint) }
            case .commit:
                SheetField("Commit, Tag or Branch (detached)") { textField("HEAD", text: $revision) }
            }

            SheetField("Location") {
                SheetFolderField(url: parentDirectory, isDisabled: isCreating) {
                    if let chosen = appState.chooseParentFolder(
                        prompt: "Select",
                        message: "Choose a parent folder for the worktree",
                        initialDirectory: parentDirectory
                    ) {
                        parentDirectory = chosen
                    }
                }
            }

            SheetField("Folder Name") {
                textField("Folder name", text: Binding(
                    get: { folderNameEdited ? folderName : suggestedFolderName },
                    set: { value in
                        guard value != suggestedFolderName || folderNameEdited else { return }
                        folderName = value
                        folderNameEdited = !value.isEmpty
                    }
                ))
            }

            Toggle("Open in a new tab", isOn: $openInTab)
                .appFont(.control)

            if let message = errorMessage ?? validationError {
                SheetNotice(kind: .error, message: message)
            }
        } accessory: {
            if isCreating { SheetProgress(label: "Creating worktree…") }
        }
        .task(id: destination.path) {
            guard !effectiveFolderName.isEmpty else {
                existingFolderConflict = false
                return
            }
            let targetPath = destination.path
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let conflicts = await Task.detached(priority: .utility) {
                FileManager.default.fileExists(atPath: targetPath)
                    && (try? FileManager.default.contentsOfDirectory(atPath: targetPath))?.isEmpty != true
            }.value
            guard !Task.isCancelled else { return }
            existingFolderConflict = conflicts
        }
    }

    /// Reviewing a branch that already exists locally uses it as it is, which may lag the remote.
    private var existingBranchNote: String? {
        guard let ref = reviewedRef,
              existingBranch == RepositoryStore.localName(ofRemoteBranch: ref.name),
              let local = store.sidebarRefs.local(named: existingBranch),
              local.target != ref.target else { return nil }
        return "Your local \(existingBranch) differs from \(ref.name) and is used as it is."
    }

    private func textField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.roundedBorder)
            .appFont(.control)
            .onSubmit { if canSubmit { create() } }
    }

    private func create() {
        guard canSubmit, let source else { return }
        let path = destination.path
        errorMessage = nil
        isCreating = true
        Task {
            do {
                try await store.addWorktree(at: path, source: source, open: openInTab)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isCreating = false
        }
    }
}
