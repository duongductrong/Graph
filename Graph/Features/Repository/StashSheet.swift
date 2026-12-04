import SwiftUI

struct StashSheetRequest: Identifiable, Equatable {
    let id = UUID()
    let paths: [String]

    init(paths: [String] = []) {
        var seen = Set<String>()
        self.paths = paths.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// Sheet for creating a stash with an optional message, staging mode, untracked toggle, or selected file scope.
struct StashSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case all
        case keepIndex
        case stagedOnly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "All changes"
            case .keepIndex: "Keep staged changes"
            case .stagedOnly: "Staged changes only"
            }
        }

        var hint: String {
            switch self {
            case .all: "Saves staged and unstaged edits, leaving a clean working tree."
            case .keepIndex: "Saves everything to the stash, but keeps already-staged changes in the index (--keep-index)."
            case .stagedOnly: "Saves only staged changes to the stash, leaving unstaged edits untouched (--staged)."
            }
        }
    }

    @Bindable var store: RepositoryStore
    let request: StashSheetRequest
    @Environment(\.dismiss) private var dismiss

    @State private var message = ""
    @State private var mode: Mode = .all
    @State private var includeUntracked = true
    @State private var scopedPaths: [String]
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @FocusState private var messageFocused: Bool

    init(store: RepositoryStore, request: StashSheetRequest) {
        self.store = store
        self.request = request
        _scopedPaths = State(initialValue: request.paths)
    }

    private var hasStaged: Bool { !store.status.staged.isEmpty }
    private var isScoped: Bool { !scopedPaths.isEmpty }

    private var confirmTitle: String {
        if isScoped {
            return scopedPaths.count == 1 ? "Stash 1 File" : "Stash \(scopedPaths.count) Files"
        }
        return "Stash"
    }

    private var placeholderMessage: String {
        if let branch = store.status.branch { return "WIP on \(branch)" }
        return "Optional stash description"
    }

    var body: some View {
        SheetScaffold(
            title: "Stash Changes",
            subtitle: store.status.branch.map { "On branch \($0)" },
            canCancel: !isSubmitting,
            confirmTitle: confirmTitle,
            canConfirm: !isSubmitting && !store.status.isClean,
            isBusy: isSubmitting,
            onCancel: { dismiss() },
            onConfirm: submit
        ) {
            SheetField("Message") {
                TextField(placeholderMessage, text: $message)
                    .textFieldStyle(.roundedBorder)
                    .focused($messageFocused)
                    .disabled(isSubmitting)
            }

            if isScoped {
                scopedFilesSection
            }

            SheetField("What to stash", hint: mode.hint) {
                Picker("What to stash", selection: $mode) {
                    Text(Mode.all.title).tag(Mode.all)
                    Text(Mode.keepIndex.title).tag(Mode.keepIndex)
                        .disabled(!hasStaged)
                    Text(Mode.stagedOnly.title).tag(Mode.stagedOnly)
                        .disabled(!hasStaged)
                }
                .labelsHidden()
                .pickerStyle(.radioGroup)
                .disabled(isSubmitting)
            }

            if mode != .stagedOnly {
                Toggle("Include untracked files", isOn: $includeUntracked)
                    .toggleStyle(.checkbox)
                    .appFont(.control)
                    .disabled(isSubmitting)
            }

            if let errorMessage {
                SheetNotice(kind: .error, message: errorMessage)
            }
        } accessory: {
            if isSubmitting {
                SheetProgress(label: "Stashing…")
            }
        }
        .onAppear { messageFocused = true }
    }

    private var scopedFilesSection: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Text(scopedPaths.count == 1 ? "Selected file (1)" : "Selected files (\(scopedPaths.count))")
                    .appFont(.caption, .semibold)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Stash all files instead") {
                    scopedPaths = []
                }
                .buttonStyle(.borderless)
                .appFont(.micro)
                .foregroundStyle(Palette.accent)
                .disabled(isSubmitting)
                .pointingHandCursor(!isSubmitting)
            }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(scopedPaths.prefix(5), id: \.self) { path in
                    Text(path)
                        .appFont(.label, design: .monospaced)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if scopedPaths.count > 5 {
                    Text("and \(scopedPaths.count - 5) more…")
                        .appFont(.micro)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
    }

    private func submit() {
        errorMessage = nil
        isSubmitting = true
        let options = GitRepository.StashOptions(
            message: message,
            includeUntracked: includeUntracked,
            keepIndex: mode == .keepIndex,
            stagedOnly: mode == .stagedOnly,
            paths: scopedPaths
        )
        Task {
            do {
                try await store.stashChanges(options)
                store.toast = Toast(kind: .success, message: isScoped ? "Selected changes stashed" : "Changes stashed")
                isSubmitting = false
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSubmitting = false
            }
        }
    }
}
