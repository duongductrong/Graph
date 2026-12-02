import SwiftUI
import AppKit

// MARK: - Changes (working copy)

struct ChangesView: View {
    @Bindable var store: RepositoryStore

    @State private var selection: Set<String> = []
    @State private var activeID: String?
    @State private var pendingDiscard: [FileChange] = []
    @State private var pendingHunkDiscard: PendingHunkDiscard?
    /// Bumped after every hunk action so the diff reloads even if the file's +/- counts did not change.
    @State private var diffRefresh = 0

    private struct PendingHunkDiscard: Identifiable {
        let id = UUID()
        let path: String
        let hunk: RawHunk
    }

    private var allChanges: [FileChange] { store.status.staged + store.status.unstaged }
    private var byID: [String: FileChange] {
        Dictionary(allChanges.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
    private var activeChange: FileChange? { activeID.flatMap { byID[$0] } }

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
        VStack(spacing: 0) {
            List(selection: $selection) {
                if !store.status.staged.isEmpty {
                    Section {
                        ForEach(store.status.staged) { c in
                            ChangeRow(change: c) { toggle(c) }
                        }
                    } header: {
                        sectionHeader("Staged", count: store.status.staged.count, action: "Unstage All", help: "Unstage All (⇧⌘U)") {
                            Task { await store.unstageAllChanges() }
                        }
                    }
                }
                if !store.status.unstaged.isEmpty {
                    Section {
                        ForEach(store.status.unstaged) { c in
                            ChangeRow(change: c) { toggle(c) }
                        }
                    } header: {
                        sectionHeader("Unstaged", count: store.status.unstaged.count, action: "Stage All", help: "Stage All (⇧⌘A)") {
                            Task { await store.stageAllChanges() }
                        }
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .frame(maxHeight: .infinity)
            .alternatingRowBackgrounds(.disabled)
            .onKeyPress(.space) {
                let items = selection.compactMap { byID[$0] }
                guard !items.isEmpty else { return .ignored }
                let unstaged = items.filter { !$0.staged }
                let staged = items.filter { $0.staged }
                if !unstaged.isEmpty {
                    let paths = unstaged.map(\.path)
                    Task { await store.perform("Staging…", reload: .workingTree) { try await $0.stage(paths) } }
                } else if !staged.isEmpty {
                    let paths = staged.map(\.path)
                    Task { await store.perform("Unstaging…", reload: .workingTree) { try await $0.unstage(paths) } }
                }
                return .handled
            }
            .onKeyPress(keys: [.delete], phases: .down) { press in
                guard press.modifiers == .command else { return .ignored }
                let unstaged = selection.compactMap { byID[$0] }.filter { !$0.staged }
                guard !unstaged.isEmpty else { return .ignored }
                pendingDiscard = unstaged
                return .handled
            }
            .contextMenu(forSelectionType: String.self) { ids in
                contextMenu(for: ids.compactMap { byID[$0] })
            } primaryAction: { ids in
                if let c = ids.compactMap({ byID[$0] }).first { store.diffRequest = source(for: c) }
            }

            CommitComposer(store: store)
                .padding(10)
        }
    }

    private func sectionHeader(_ title: String, count: Int, action: String, help: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title).appFont(.caption, .semibold)
            Text("\(count)").appFont(.micro, .medium).monospacedDigit()
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(.quaternary, in: Capsule())
                .foregroundStyle(.secondary)
            Spacer()
            Button(action: perform) {
                Text(action)
                    .appFont(.micro, .medium)
            }
            .glassButtonStyle()
            .controlSize(.small)
            .pointingHandCursor()
            .help(help)
        }
        .textCase(nil)
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func contextMenu(for items: [FileChange]) -> some View {
        if !items.isEmpty {
            let unstaged = items.filter { !$0.staged }
            let staged = items.filter { $0.staged }
            if !unstaged.isEmpty {
                Button("Stage") {
                    let paths = unstaged.map(\.path)
                    Task { await store.perform("Staging…", reload: .workingTree) { try await $0.stage(paths) } }
                }
            }
            if !staged.isEmpty {
                Button("Unstage") {
                    let paths = staged.map(\.path)
                    Task { await store.perform("Unstaging…", reload: .workingTree) { try await $0.unstage(paths) } }
                }
            }
            if !unstaged.isEmpty {
                Button("Discard…", role: .destructive) { pendingDiscard = unstaged }
            }
            Divider()
            if let first = items.first {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(items.map { store.repo.url.appendingPathComponent($0.path) })
                }
                Button("Open with Default App") {
                    NSWorkspace.shared.open(store.repo.url.appendingPathComponent(first.path))
                }
                .disabled(first.status == .deleted)
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
                }
            }
        }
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
                        store.diffRequest = source(for: c)
                    } label: { Image(systemName: "arrow.up.forward.app") }
                    .buttonStyle(.borderless)
                    .help("Open in Separate Window")
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                Divider()
                // Keyed by file only: staging a hunk reloads the diff in place instead of resetting the scroll position.
                DiffContentView(repo: store.repo, source: source(for: c),
                                refreshToken: "\(c.id)|\(c.additions)|\(c.deletions)|\(diffRefresh)",
                                hunkActions: handleHunk)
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
            // Untracked file: nothing to split, stage it whole.
            Task {
                await store.perform("Staging…", success: "File staged", reload: .workingTree) { try await $0.stage([path]) }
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
        }
    }

    private func toggle(_ c: FileChange) {
        let paths = [c.path]
        if c.staged { Task { await store.perform("Unstaging…", reload: .workingTree) { try await $0.unstage(paths) } } }
        else { Task { await store.perform("Staging…", reload: .workingTree) { try await $0.stage(paths) } } }
    }

    /// Keep selection valid when files move between sections or disappear.
    private func reconcileSelection() {
        let map = byID
        var next = Set<String>()
        for id in selection {
            if map[id] != nil { next.insert(id); continue }
            let path = String(id.dropFirst(2))
            let flipped = (id.hasPrefix("S:") ? "W:" : "S:") + path
            if map[flipped] != nil { next.insert(flipped) }
        }
        if next != selection { selection = next }
        if let a = activeID, map[a] == nil {
            let flipped = (a.hasPrefix("S:") ? "W:" : "S:") + a.dropFirst(2)
            activeID = map[flipped] != nil ? flipped : next.first
        }
        // Show something useful by default: select the first changed file.
        if selection.isEmpty, activeID == nil, let first = allChanges.first {
            selection = [first.id]
            activeID = first.id
        }
    }
}

// MARK: - Row

private struct ChangeRow: View {
    let change: FileChange
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            FileStatusBadge(status: change.status)
            VStack(alignment: .leading, spacing: 0) {
                Text(change.fileName).lineLimit(1).truncationMode(.middle)
                if !change.directory.isEmpty {
                    Text(change.directory).appFont(.micro).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                }
            }
            Spacer(minLength: 4)
            if hovering {
                // Not `glassButtonStyle`: that is a capsule sized by its glyph, which squashes "minus" into a sliver.
                Button(action: toggle) {
                    Image(systemName: change.staged ? "minus" : "plus")
                        .appFont(.body, .bold)
                        .foregroundStyle(.primary)
                        .frame(width: Sizing.rowButton, height: Sizing.rowButton)
                        .contentShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                        .glassSquare()
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
                .help(change.staged ? "Unstage" : "Stage")
                .accessibilityLabel(change.staged ? "Unstage" : "Stage")
                .transition(.opacity)
            }
            HStack(spacing: 4) {
                if change.additions > 0 { Text("+\(change.additions)").foregroundStyle(Palette.addition) }
                if change.deletions > 0 { Text("−\(change.deletions)").foregroundStyle(Palette.deletion) }
            }
            .appFont(.label, .medium, design: .monospaced)
        }
        // Reserve the hover button's height so single-line rows don't grow when it appears.
        .frame(minHeight: Sizing.rowButton)
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .tag(change.id)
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
                    .help("Put back the message you had before generating")
            }
        }
    }

    private func toggleGeneration() {
        if let task = generationTask { task.cancel(); return }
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
            await store.perform(isAmend ? "Amending…" : "Committing…", success: isAmend ? "Commit amended" : "Committed") {
                try await $0.commit(message: message, amend: isAmend)
            }
            committing = false
            if store.toast?.kind != .error {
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
                let ref = stash.ref
                store.sidebarSelection = .history
                Task { await store.perform("Dropping stash…", success: "Stash dropped") { try await $0.stashDrop(ref) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This cannot be undone.") }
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
                    .pointerStyleColumnResize()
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

private extension View {
    @ViewBuilder
    func pointerStyleColumnResize() -> some View {
        if #available(macOS 15.0, *) {
            self.pointerStyle(.columnResize)
        } else {
            self.onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
        }
    }
}
