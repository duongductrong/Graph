import SwiftUI
import AppKit

// MARK: - Changes (working copy)

struct ChangesView: View {
    @Bindable var store: RepositoryStore

    @State private var selection: Set<String> = []
    @State private var activeID: String?
    @State private var pendingDiscard: [FileChange] = []
    @State private var pendingHunkDiscard: PendingHunkDiscard?
    @State private var pendingLinesDiscard: PendingLinesDiscard?
    /// Bumped after every hunk action so the diff reloads even if the file's +/- counts did not change.
    @State private var diffRefresh = 0

    private struct PendingHunkDiscard: Identifiable {
        let id = UUID()
        let path: String
        let hunk: RawHunk
    }

    private struct PendingLinesDiscard: Identifiable {
        let id = UUID()
        let path: String
        let hunk: RawHunk
        let lines: IndexSet
    }

    @State private var listCache = ChangeListCache()

    /// Rebuilt only when the staged / unstaged files change, so reading it from `body` and handlers is free.
    private var index: ChangeListIndex { listCache.index(staged: store.status.staged, unstaged: store.status.unstaged) }
    private var activeChange: FileChange? { activeID.flatMap { index.change($0) } }

    var body: some View {
        VStack(spacing: 0) {
            if let op = store.status.operation {
                OperationBanner(store: store, operation: op)
            }
            mainContent
        }
        .alert("Discard hunk?", isPresented: Binding(get: { pendingHunkDiscard != nil }, set: { if !$0 { pendingHunkDiscard = nil } })) {
            Button("Discard Hunk", role: .destructive) {
                if let p = pendingHunkDiscard {
                    pendingHunkDiscard = nil
                    Task {
                        await store.perform("Discarding hunk…", success: "Hunk discarded", reload: .workingTree) {
                            try await $0.applyHunk(.discard, path: p.path, hunk: p.hunk)
                        }
                        diffRefresh += 1
                    }
                }
            }
            Button("Cancel", role: .cancel) { pendingHunkDiscard = nil }
        } message: {
            if let p = pendingHunkDiscard {
                Text("\(p.hunk.additions) added and \(p.hunk.deletions) removed line\(p.hunk.additions + p.hunk.deletions == 1 ? "" : "s") in “\((p.path as NSString).lastPathComponent)” will be reverted. This cannot be undone.")
            }
        }
        .alert("Discard selected lines?", isPresented: Binding(get: { pendingLinesDiscard != nil }, set: { if !$0 { pendingLinesDiscard = nil } })) {
            Button("Discard Lines", role: .destructive) {
                if let p = pendingLinesDiscard {
                    pendingLinesDiscard = nil
                    Task {
                        await store.perform("Discarding lines…", success: "Lines discarded", reload: .workingTree) {
                            try await $0.applyLines(.discard, path: p.path, hunk: p.hunk, selectedLines: p.lines)
                        }
                        diffRefresh += 1
                    }
                }
            }
            Button("Cancel", role: .cancel) { pendingLinesDiscard = nil }
        } message: {
            if let p = pendingLinesDiscard {
                let n = p.lines.count
                Text("\(n) selected line\(n == 1 ? "" : "s") in “\((p.path as NSString).lastPathComponent)” will be reverted. This cannot be undone.")
            }
        }
    }

    private var mainContent: some View {
        Group {
            if store.status.staged.isEmpty && store.status.unstaged.isEmpty && store.status.operation == nil {
                ContentUnavailableView {
                    Label("Working Tree Clean", systemImage: "checkmark.circle")
                } description: {
                    if let branch = store.status.branch {
                        Text("No uncommitted changes on \(Text(branch).monospaced()).")
                    } else {
                        Text("No uncommitted changes in this checkout.")
                    }
                } actions: {
                    Button("View History") { store.sidebarSelection = .history }
                        .glassButtonStyle()
                        .controlSize(.large)
                        .pointingHandCursor()
                }
            } else {
                FixedLeadingSplit(width: Sizing.changesListWidth, trailingMin: Sizing.changesDetailMinWidth,
                                  storageKey: "changes.listWidth") {
                    leftColumn
                } trailing: {
                    diffPane
                }
            }
        }
        .onChange(of: selection) { old, new in
            if new.count == 1 { activeID = new.first }
            else if let a = activeID, new.contains(a) { }
            else { activeID = new.first ?? activeID }
        }
        .onChange(of: store.status) { _, _ in reconcileSelection() }
        .onAppear { reconcileSelection() }
        .alert("Discard changes?", isPresented: Binding(get: { !pendingDiscard.isEmpty }, set: { if !$0 { pendingDiscard = [] } })) {
            Button("Discard", role: .destructive) {
                let items = pendingDiscard
                pendingDiscard = []
                Task { await store.perform("Discarding…", success: "Changes discarded", reload: .workingTree) { try await $0.discard(items) } }
            }
            Button("Cancel", role: .cancel) { pendingDiscard = [] }
        } message: {
            Text(pendingDiscard.count == 1
                 ? "“\(pendingDiscard[0].fileName)” will be reverted. This cannot be undone."
                 : "\(pendingDiscard.count) files will be reverted. This cannot be undone.")
        }
    }

    // MARK: Left

    private var leftColumn: some View {
        let index = index
        return VStack(spacing: 0) {
            ChangeListView(index: index, version: listCache.version, selection: $selection, actions: listActions)
                .frame(maxHeight: .infinity)

            CommitComposer(store: store)
                .padding(10)
        }
    }

    private var listActions: ChangeListActions {
        ChangeListActions(
            toggle: { toggle($0) },
            stage: { items in
                let paths = items.map(\.path)
                Task { await store.perform("Staging…", reload: .workingTree) { try await $0.stage(paths) } }
            },
            unstage: { items in
                let paths = items.map(\.path)
                Task { await store.perform("Unstaging…", reload: .workingTree) { try await $0.unstage(paths) } }
            },
            discard: { pendingDiscard = $0 },
            stash: { items in store.presentStashSheet(paths: items.map(\.path)) },
            activate: { store.diffRequest = source(for: $0) },
            stageAll: { Task { await store.stageAllChanges() } },
            unstageAll: { Task { await store.unstageAllChanges() } },
            reveal: { items in
                NSWorkspace.shared.activateFileViewerSelecting(items.map { store.repo.url.appendingPathComponent($0.path) })
            },
            open: { NSWorkspace.shared.open(store.repo.url.appendingPathComponent($0.path)) },
            copyPaths: { items in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
            },
            openSubmodule: { item in
                store.openSubmodule(at: store.repo.url.appendingPathComponent(item.path).path)
            },
            updateSubmodule: { item in
                Task { await store.updateSubmodule(at: item.path) }
            }
        )
    }

    // MARK: Right

    @ViewBuilder
    private var diffPane: some View {
        if let c = activeChange {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    FileStatusBadge(status: c.status)
                    Text(c.path).appFont(.control, .medium).lineLimit(1).truncationMode(.middle)
                    Text(c.staged ? "Staged" : "Unstaged")
                        .appFont(.micro, .medium).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                    Spacer()
                    Button {
                        store.openDiff(source(for: c), showBlame: true)
                    } label: { Image(systemName: "person.text.rectangle") }
                    .buttonStyle(.borderless)
                    .pointingHandCursor()
                    .help("Open Blame in Separate Window")
                    Button {
                        store.openDiff(source(for: c), showBlame: false)
                    } label: { Image(systemName: "arrow.up.forward.app") }
                    .buttonStyle(.borderless)
                    .pointingHandCursor()
                    .help("Open in Separate Window")
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                Divider()
                // Keyed by file only: staging a hunk reloads the diff in place instead of resetting the scroll position.
                DiffContentView(repo: store.repo, source: source(for: c),
                                refreshToken: "\(c.id)|\(c.additions)|\(c.deletions)|\(diffRefresh)|\(store.workingTreeVersion)",
                                findTriggerToken: store.focusDiffFindToken,
                                hunkActions: handleHunk,
                                lineActions: handleLines)
                    .id(c.id)
            }
        } else {
            ContentUnavailableView("Select a File", systemImage: "doc.text.magnifyingglass",
                                   description: Text("Choose a changed file to see its diff."))
        }
    }

    // MARK: Helpers

    private func source(for c: FileChange) -> DiffSource {
        c.staged ? .staged(path: c.path) : .workingTree(path: c.path)
    }

    private func handleHunk(_ action: HunkAction, _ entry: HunkEntry, _ path: String) {
        guard let hunk = entry.hunk else {
            // Untracked file or gitlink pointer: nothing to split, stage or unstage it whole.
            Task {
                if action == .unstage {
                    await store.perform("Unstaging…", success: "Unstaged", reload: .workingTree) { try await $0.unstage([path]) }
                } else {
                    await store.perform("Staging…", success: "Staged", reload: .workingTree) { try await $0.stage([path]) }
                }
                diffRefresh += 1
            }
            return
        }
        switch action {
        case .discard:
            pendingHunkDiscard = PendingHunkDiscard(path: path, hunk: hunk)
        case .stage:
            Task {
                await store.perform("Staging hunk…", success: "Hunk staged", reload: .workingTree) { try await $0.applyHunk(.stage, path: path, hunk: hunk) }
                diffRefresh += 1
            }
        case .unstage:
            Task {
                await store.perform("Unstaging hunk…", success: "Hunk unstaged", reload: .workingTree) { try await $0.applyHunk(.unstage, path: path, hunk: hunk) }
                diffRefresh += 1
            }
        case .clearSelection:
            break
        }
    }

    private func handleLines(_ action: HunkAction, _ hunk: RawHunk, _ lines: IndexSet, _ path: String) {
        switch action {
        case .discard:
            pendingLinesDiscard = PendingLinesDiscard(path: path, hunk: hunk, lines: lines)
        case .stage:
            Task {
                let n = lines.count
                await store.perform("Staging lines…", success: "Staged \(n) line\(n == 1 ? "" : "s")", reload: .workingTree) {
                    try await $0.applyLines(.stage, path: path, hunk: hunk, selectedLines: lines)
                }
                diffRefresh += 1
            }
        case .unstage:
            Task {
                let n = lines.count
                await store.perform("Unstaging lines…", success: "Unstaged \(n) line\(n == 1 ? "" : "s")", reload: .workingTree) {
                    try await $0.applyLines(.unstage, path: path, hunk: hunk, selectedLines: lines)
                }
                diffRefresh += 1
            }
        case .clearSelection:
            break
        }
    }

    private func toggle(_ c: FileChange) {
        let paths = [c.path]
        if c.staged { Task { await store.perform("Unstaging…", reload: .workingTree) { try await $0.unstage(paths) } } }
        else { Task { await store.perform("Staging…", reload: .workingTree) { try await $0.stage(paths) } } }
    }

    /// Keep selection valid when files move between sections or disappear.
    private func reconcileSelection() {
        let next = index.reconciled(selection: selection, activeID: activeID)
        if next.selection != selection { selection = next.selection }
        if next.activeID != activeID { activeID = next.activeID }
    }
}

// MARK: - Commit composer

private struct CommitComposer: View {
    @Bindable var store: RepositoryStore
    @State private var summary = ""
    @State private var details = ""
    @State private var amend = false
    @State private var prefilled: String?
    @State private var committing = false
    @State private var generationTask: Task<Void, Never>?
    @State private var generationNote: String?
    @State private var previousMessage: (summary: String, details: String)?
    @FocusState private var summaryFocused: Bool

    private var isGenerating: Bool { generationTask != nil }
    private var hasChanges: Bool { !store.status.staged.isEmpty || !store.status.unstaged.isEmpty }

    private var canCommit: Bool {
        let hasMessage = !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasContent = !store.status.staged.isEmpty || amend || store.status.mergeInProgress
        return hasMessage && hasContent && !committing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Summary", text: $summary)
                    .textFieldStyle(.plain)
                    .appFont(.body, .medium)
                    .focused($summaryFocused)
                subjectCounter
                generateButton
            }
            Divider()
            ZStack(alignment: .topLeading) {
                TextEditor(text: $details)
                    .appFont(.control)
                    .scrollContentBackground(.hidden)
                    .frame(height: 64)
                    .padding(.horizontal, -5)
                if details.isEmpty {
                    Text("Description").appFont(.control).foregroundStyle(.tertiary).allowsHitTesting(false)
                }
            }
            if generationNote != nil || previousMessage != nil {
                generationFootnote
            }
            HStack(spacing: 6) {
                Toggle("Amend", isOn: $amend).toggleStyle(.checkbox).controlSize(.small)
                    .help("Amend the previous commit (⌥⌘A)")
                Spacer()
                GlassGroup(spacing: Spacing.s) {
                    HStack(spacing: Spacing.s) {
                        Button {
                            commit()
                        } label: {
                            Text(amend ? "Amend Commit" : (store.status.mergeInProgress ? "Commit Merge" : "Commit"))
                                .frame(minWidth: 70)
                        }
                        .glassButtonStyle(prominent: true)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(!canCommit)
                        .pointingHandCursor(canCommit)
                        .help("Commit staged changes (⌘↩)")
                        commitMenu
                    }
                }
            }
        }
        .background {
            // ⇧⌘↩ commits and pushes (menu items alone are not reliable key equivalents).
            Button("") { commit(push: true) }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(!canCommit)
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .padding(12)
        .glassCard(cornerRadius: Radius.panel)
        .onAppear { prefillMerge(); consumeRestoredMessage() }
        .onChange(of: store.restoredCommitMessage) { _, _ in consumeRestoredMessage() }
        .onChange(of: store.focusCommitSummaryToken) { _, _ in summaryFocused = true }
        .onChange(of: store.toggleAmendToken) { _, _ in amend.toggle() }
        .onChange(of: store.status.mergeInProgress) { _, _ in prefillMerge() }
        .onChange(of: amend) { _, on in
            if on { Task { await prefillAmend() } }
            else if let p = prefilled, combined == p { summary = ""; details = ""; prefilled = nil }
        }
        .onDisappear { generationTask?.cancel() }
    }

    // MARK: Subject length / commit menu

    private enum SubjectLength { case ok, warn, error }
    private var subjectLength: SubjectLength {
        summary.count > 72 ? .error : (summary.count > 50 ? .warn : .ok)
    }

    private var subjectCounter: some View {
        let color: Color = switch subjectLength {
        case .ok: Color.secondary.opacity(0.6)
        case .warn: Palette.warning
        case .error: Palette.critical
        }
        return Text("\(summary.count)")
            .appFont(.micro, subjectLength == .ok ? .regular : .semibold, design: .monospaced)
            .foregroundStyle(color)
            .padding(.horizontal, subjectLength == .ok ? 0 : 5).padding(.vertical, 1)
            .background(subjectLength == .ok ? Color.clear : color.opacity(0.14), in: Capsule())
            .help(subjectHelp)
    }

    private var subjectHelp: String {
        switch subjectLength {
        case .ok: "Summary length (aim for 50 or fewer)"
        case .warn: "\(summary.count) characters: summaries over 50 are often truncated in git logs"
        case .error: "\(summary.count) characters: over 72, this will wrap or truncate almost everywhere"
        }
    }

    private var commitMenu: some View {
        Menu {
            Button("Commit & Push") { commit(push: true) }
                .disabled(!canCommit)
            Divider()
            Button("Undo Last Commit") { Task { await store.undoLastCommit() } }
                .disabled(store.headSHA == nil)
        } label: {
            GlassMenuLabel(showIndicator: false, horizontalPadding: Spacing.m) {
                Image(systemName: "chevron.down")
                    .appFont(.micro, .semibold)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .pointingHandCursor()
        .help("More commit actions: Commit & Push (⇧⌘↩), Undo Last Commit (⌥⌘Z)")
    }

    /// Puts the message of an undone commit back into the composer (keeping any text it replaces restorable).
    private func consumeRestoredMessage() {
        guard let message = store.restoredCommitMessage else { return }
        store.restoredCommitMessage = nil
        let hadText = !(summary + details).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hadText, combined != prefilled { previousMessage = (summary, details) }
        setMessage(message)
        generationNote = nil
        amend = false
        summaryFocused = true
    }

    // MARK: AI generation

    private var generateButton: some View {
        Button(action: toggleGeneration) {
            ZStack {
                if isGenerating {
                    ProgressView().controlSize(.small).scaleEffect(0.65)
                } else {
                    Image(systemName: "sparkles").foregroundStyle(hasChanges ? Palette.accent : Color.secondary)
                }
            }
            .frame(width: 18, height: 18)
        }
        .buttonStyle(.borderless)
        .keyboardShortcut("g", modifiers: [.command, .shift])
        .disabled(!isGenerating && !hasChanges)
        .pointingHandCursor(isGenerating || hasChanges)
        .help(generateHelp)
    }

    private var generateHelp: String {
        if isGenerating { return "Generating commit message… click to cancel (⌘⇧G)" }
        if !hasChanges { return "No changes to describe. Edit or stage some files first." }
        let source = store.status.staged.isEmpty ? "Nothing is staged, so unstaged changes will be used" : "Uses your staged changes"
        return "Generate commit message with \(AISettings.load().provider.displayName) (⌘⇧G). \(source)."
    }

    private var generationFootnote: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles").appFont(.micro).foregroundStyle(.tertiary)
            if let note = generationNote {
                Text(note).appFont(.micro).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            if previousMessage != nil {
                Button("Restore previous", action: restorePreviousMessage)
                    .buttonStyle(.borderless).appFont(.micro)
                    .foregroundStyle(Palette.accent)
                    .pointingHandCursor()
                    .help("Put back the message you had before generating")
            }
        }
    }

    private func toggleGeneration() {
        if let task = generationTask { task.cancel(); return }
        guard LicenseStore.shared.require(.aiCommit) else { return }
        let repo = store.repo
        let before = (summary: summary, details: details)
        generationTask = Task {
            defer { generationTask = nil }
            do {
                let result = try await CommitMessageGenerator().generate(repo: repo)
                try Task.checkCancellation()
                let hadText = !(before.summary + before.details).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                previousMessage = hadText ? before : nil
                let lines = result.text.components(separatedBy: "\n")
                summary = lines.first ?? ""
                details = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                generationNote = result.note
            } catch is CancellationError {
                // User cancelled; leave the message untouched.
            } catch {
                store.show(error)
            }
        }
    }

    private func restorePreviousMessage() {
        guard let previous = previousMessage else { return }
        summary = previous.summary
        details = previous.details
        previousMessage = nil
        generationNote = nil
    }

    private var combined: String { details.isEmpty ? summary : summary + "\n\n" + details }

    private func setMessage(_ msg: String) {
        let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.components(separatedBy: "\n")
        summary = parts.first ?? ""
        details = parts.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        prefilled = combined
    }

    private func prefillAmend() async {
        guard let sha = store.headSHA, let c = try? await store.repo.commit(sha) else { return }
        if summary.isEmpty || summary == prefilled { setMessage(c.fullMessage) }
    }

    private func prefillMerge() {
        guard store.status.mergeInProgress, summary.isEmpty else { return }
        let repo = store.repo
        Task {
            guard let dir = try? await repo.raw(["rev-parse", "--git-dir"]).trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            let base = dir.hasPrefix("/") ? URL(fileURLWithPath: dir) : repo.url.appendingPathComponent(dir)
            let file = base.appendingPathComponent("MERGE_MSG")
            if let text = try? String(contentsOf: file, encoding: .utf8) {
                let cleaned = text.components(separatedBy: "\n").filter { !$0.hasPrefix("#") }.joined(separator: "\n")
                if summary.isEmpty { setMessage(cleaned) }
            }
        }
    }

    private func commit(push: Bool = false) {
        guard canCommit else { return }
        let message = combined.trimmingCharacters(in: .whitespacesAndNewlines)
        let isAmend = amend
        committing = true
        Task {
            let committed = await store.perform(isAmend ? "Amending…" : "Committing…", success: isAmend ? "Commit amended" : "Committed") {
                try await $0.commit(message: message, amend: isAmend)
            }
            committing = false
            if committed {
                summary = ""; details = ""; amend = false; prefilled = nil
                previousMessage = nil; generationNote = nil
                if push { await store.push() }
            }
        }
    }
}

// MARK: - Operation in progress

/// Banner shown while a merge / rebase / cherry-pick / revert is paused.
private struct OperationBanner: View {
    @Bindable var store: RepositoryStore
    let operation: RepoOperation
    @State private var confirmAbort = false

    private var conflictCount: Int { store.status.conflicted.count }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: conflictCount > 0 ? "exclamationmark.triangle.fill" : "arrow.triangle.merge")
                .foregroundStyle(Palette.conflict)
            VStack(alignment: .leading, spacing: 1) {
                Text(operation.inProgressTitle).appFont(.caption, .semibold)
                Text(detail).appFont(.micro).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            GlassGroup(spacing: Spacing.s) {
                HStack(spacing: Spacing.s) {
                    if conflictCount > 0 {
                        Button("Resolve Conflicts") { store.sidebarSelection = .conflicts }
                            .glassButtonStyle()
                            .pointingHandCursor()
                    }
                    if operation.canSkip {
                        Button("Skip") { Task { await store.advanceOperation(.skip) } }
                            .glassButtonStyle()
                            .pointingHandCursor()
                            .help("Drop the current step and move on")
                    }
                    Button("Abort…", role: .destructive) { confirmAbort = true }
                        .glassButtonStyle()
                        .pointingHandCursor()
                    Button("Continue") { Task { await store.advanceOperation(.continue) } }
                        .glassButtonStyle(prominent: true)
                        .disabled(conflictCount > 0)
                        .pointingHandCursor(conflictCount == 0)
                        .help(conflictCount > 0 ? "Resolve all conflicts first" : "Continue the \(operation.command)")
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassCard(cornerRadius: Radius.card, tint: Palette.conflict)
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)
        .confirmationDialog("Abort \(operation.command)?", isPresented: $confirmAbort, titleVisibility: .visible) {
            Button("Abort \(operation.title)", role: .destructive) { Task { await store.advanceOperation(.abort) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everything done so far is thrown away and the repository returns to how it was before the \(operation.command) started.")
        }
    }

    private var detail: String {
        if conflictCount > 0 {
            return "\(conflictCount) file\(conflictCount == 1 ? " has" : "s have") conflicts. Resolve them, then continue."
        }
        switch operation {
        case .merge: return "All conflicts are resolved. Continue to create the merge commit."
        case .rebase: return "No conflicts. Continue to apply the remaining commits."
        case .cherryPick: return "No conflicts. Continue to commit the picked changes."
        case .revert: return "No conflicts. Continue to commit the revert."
        }
    }
}

// MARK: - Stash detail

struct StashDetailView: View {
    @Bindable var store: RepositoryStore
    let stash: Stash

    @State private var files: [CommitFile] = []
    @State private var selected: String?
    @State private var loaded = false
    @State private var confirmDrop = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                Group {
                    if !loaded {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if files.isEmpty {
                        ContentUnavailableView("No Tracked Changes", systemImage: "tray")
                    } else {
                        List(files, selection: $selected) { f in
                            HStack(spacing: 8) {
                                FileStatusBadge(status: f.status)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text((f.path as NSString).lastPathComponent).lineLimit(1)
                                    let dir = (f.path as NSString).deletingLastPathComponent
                                    if !dir.isEmpty {
                                        Text(dir).appFont(.micro).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                                    }
                                }
                                Spacer(minLength: 4)
                                HStack(spacing: 4) {
                                    if f.additions > 0 { Text("+\(f.additions)").foregroundStyle(Palette.addition) }
                                    if f.deletions > 0 { Text("−\(f.deletions)").foregroundStyle(Palette.deletion) }
                                }
                                .appFont(.label, .medium, design: .monospaced)
                            }
                            .tag(f.id)
                        }
                        .listStyle(.inset)
                        .scrollContentBackground(.hidden)
                    }
                }
                .frame(minWidth: 240, idealWidth: 300, maxWidth: 440)

                Group {
                    if let path = selected {
                        DiffContentView(repo: store.repo, source: .commit(sha: stash.sha, path: path)).id(path)
                    } else {
                        ContentUnavailableView("Select a File", systemImage: "doc.text.magnifyingglass")
                    }
                }
                .frame(minWidth: 300, maxWidth: .infinity)
            }
        }
        .task(id: stash.sha) {
            loaded = false
            files = (try? await store.repo.commitFiles(stash.sha)) ?? []
            selected = files.first?.id
            loaded = true
        }
        .confirmationDialog("Drop \(stash.ref)?", isPresented: $confirmDrop, titleVisibility: .visible) {
            Button("Drop Stash", role: .destructive) {
                store.sidebarSelection = .history
                Task { await store.dropStash(stash) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You can restore dropped stashes during this session from the toast or Reflog.") }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "tray.full.fill").appFont(.title).foregroundStyle(Palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(stash.message).appFont(.body, .bold).lineLimit(2)
                Text("\(stash.ref) · \(stash.date.graphDateTime)").appFont(.micro).foregroundStyle(.secondary)
            }
            Spacer()
            GlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    Button("Apply") {
                        let ref = stash.ref
                        Task { await store.perform("Applying stash…", success: "Stash applied") { try await $0.stashApply(ref) } }
                    }
                    .glassButtonStyle()
                    .pointingHandCursor()
                    Button("Pop") {
                        let ref = stash.ref
                        store.sidebarSelection = .changes
                        Task { await store.perform("Popping stash…", success: "Stash popped") { try await $0.stashPop(ref) } }
                    }
                    .glassButtonStyle(prominent: true)
                    .pointingHandCursor()
                    Button("Drop", role: .destructive) { confirmDrop = true }
                        .glassButtonStyle()
                        .pointingHandCursor()
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

// MARK: - Split

/// Two panes with a draggable divider where only the leading pane has a width of its own.
///
/// Used instead of `HSplitView`: that wraps each pane in its own hosting view and re-proposes sizes to both on every
/// layout, so opening / closing the sidebar (which resizes this whole screen on every animation frame) re-laid out the
/// file list and the commit composer (a `List`, a `TextEditor` and glass controls) each frame. Here the leading pane
/// is always proposed the same fixed width, so SwiftUI reuses its layout and only the trailing pane follows the window.
private struct FixedLeadingSplit<Leading: View, Trailing: View>: View {
    let width: (min: CGFloat, ideal: CGFloat, max: CGFloat)
    let trailingMin: CGFloat
    @AppStorage private var stored: Double
    @State private var dragStart: Double?
    private let leading: Leading
    private let trailing: Trailing

    init(width: (min: CGFloat, ideal: CGFloat, max: CGFloat), trailingMin: CGFloat, storageKey: String,
         @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.width = width
        self.trailingMin = trailingMin
        _stored = AppStorage(wrappedValue: Double(width.ideal), storageKey)
        self.leading = leading()
        self.trailing = trailing()
    }

    private var leadingWidth: CGFloat { min(width.max, max(width.min, CGFloat(stored))) }

    var body: some View {
        HStack(spacing: 0) {
            leading
                .frame(width: leadingWidth)
                .frame(maxHeight: .infinity)
            handle
                .zIndex(1)   // above both panes, so the whole grab area (which overlaps them) takes the drag
            trailing
                .frame(minWidth: trailingMin, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// A 1pt separator with a wider hit area for dragging.
    private var handle: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .columnResizeCursor()
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                let start = dragStart ?? Double(leadingWidth)
                                dragStart = start
                                let next = min(Double(width.max), max(Double(width.min), start + drag.translation.width))
                                if next != stored { stored = next }
                            }
                            .onEnded { _ in dragStart = nil }
                    )
            }
    }
}
