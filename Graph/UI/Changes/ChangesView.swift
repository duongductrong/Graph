import SwiftUI
import AppKit

// MARK: - Changes (working copy)

struct ChangesView: View {
    @Bindable var store: RepositoryStore

    @State private var selection: Set<String> = []
    @State private var activeID: String?
    @State private var pendingDiscard: [FileChange] = []

    private var allChanges: [FileChange] { store.status.staged + store.status.unstaged }
    private var byID: [String: FileChange] {
        Dictionary(allChanges.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
    private var activeChange: FileChange? { activeID.flatMap { byID[$0] } }

    var body: some View {
        Group {
            if store.status.staged.isEmpty && store.status.unstaged.isEmpty && !store.status.mergeInProgress {
                ContentUnavailableView {
                    Label("Working Tree Clean", systemImage: "checkmark.seal")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(GraphPalette.addition)
                } description: {
                    Text("There are no changes to commit on \(store.status.branch ?? "this checkout").")
                }
            } else {
                HSplitView {
                    leftColumn
                        .frame(minWidth: 280, idealWidth: 330, maxWidth: 480, maxHeight: .infinity)
                    diffPane
                        .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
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
                Task { await store.perform("Discarding…", success: "Changes discarded") { try await $0.discard(items) } }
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
                        sectionHeader("Staged", count: store.status.staged.count, action: "Unstage All", icon: "minus.circle") {
                            Task { await store.perform("Unstaging…") { try await $0.unstageAll() } }
                        }
                    }
                }
                if !store.status.unstaged.isEmpty {
                    Section {
                        ForEach(store.status.unstaged) { c in
                            ChangeRow(change: c) { toggle(c) }
                        }
                    } header: {
                        sectionHeader("Unstaged", count: store.status.unstaged.count, action: "Stage All", icon: "plus.circle") {
                            Task { await store.perform("Staging…") { try await $0.stageAll() } }
                        }
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .frame(maxHeight: .infinity)
            .alternatingRowBackgrounds(.disabled)
            .contextMenu(forSelectionType: String.self) { ids in
                contextMenu(for: ids.compactMap { byID[$0] })
            } primaryAction: { ids in
                if let c = ids.compactMap({ byID[$0] }).first { store.diffRequest = source(for: c) }
            }

            CommitComposer(store: store)
                .padding(10)
        }
    }

    private func sectionHeader(_ title: String, count: Int, action: String, icon: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            Text("\(count)").font(.caption.weight(.medium)).monospacedDigit()
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(.quaternary, in: Capsule())
                .foregroundStyle(.secondary)
            Spacer()
            Button(action: perform) {
                Label(action, systemImage: icon).labelStyle(.titleOnly).font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(GraphPalette.accent)
        }
        .textCase(nil)
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func contextMenu(for items: [FileChange]) -> some View {
        if !items.isEmpty {
            let unstaged = items.filter { !$0.staged }
            let staged = items.filter { $0.staged }
            if !unstaged.isEmpty {
                Button("Stage") {
                    let paths = unstaged.map(\.path)
                    Task { await store.perform("Staging…") { try await $0.stage(paths) } }
                }
            }
            if !staged.isEmpty {
                Button("Unstage") {
                    let paths = staged.map(\.path)
                    Task { await store.perform("Unstaging…") { try await $0.unstage(paths) } }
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
                    Text(c.path).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(c.staged ? "Staged" : "Unstaged")
                        .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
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
                DiffContentView(repo: store.repo, source: source(for: c))
                    .id("\(c.id)|\(c.additions)|\(c.deletions)")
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

    private func toggle(_ c: FileChange) {
        let paths = [c.path]
        if c.staged { Task { await store.perform("Unstaging…") { try await $0.unstage(paths) } } }
        else { Task { await store.perform("Staging…") { try await $0.stage(paths) } } }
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
                    Text(change.directory).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                }
            }
            Spacer(minLength: 4)
            if hovering {
                Button(action: toggle) {
                    Image(systemName: change.staged ? "minus.circle.fill" : "plus.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(change.staged ? Color.secondary : GraphPalette.addition)
                }
                .buttonStyle(.borderless)
                .help(change.staged ? "Unstage" : "Stage")
                .transition(.opacity)
            }
            HStack(spacing: 4) {
                if change.additions > 0 { Text("+\(change.additions)").foregroundStyle(GraphPalette.addition) }
                if change.deletions > 0 { Text("−\(change.deletions)").foregroundStyle(GraphPalette.deletion) }
            }
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
        }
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
    @FocusState private var summaryFocused: Bool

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
                    .font(.system(size: 13, weight: .medium))
                    .focused($summaryFocused)
                Text("\(summary.count)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(summary.count > 72 ? Color.orange : Color.secondary.opacity(0.6))
                    .help(summary.count > 72 ? "Summary is longer than 72 characters" : "Summary length")
            }
            Divider()
            ZStack(alignment: .topLeading) {
                TextEditor(text: $details)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .frame(height: 64)
                    .padding(.horizontal, -5)
                if details.isEmpty {
                    Text("Description").font(.system(size: 12)).foregroundStyle(.tertiary).allowsHitTesting(false)
                }
            }
            HStack {
                Toggle("Amend", isOn: $amend).toggleStyle(.checkbox).controlSize(.small)
                Spacer()
                Button {
                    commit()
                } label: {
                    Text(amend ? "Amend Commit" : (store.status.mergeInProgress ? "Commit Merge" : "Commit"))
                        .frame(minWidth: 70)
                }
                .glassButtonStyle(prominent: true)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canCommit)
            }
        }
        .padding(12)
        .glassCard(cornerRadius: 14)
        .onAppear { prefillMerge() }
        .onChange(of: store.status.mergeInProgress) { _, _ in prefillMerge() }
        .onChange(of: amend) { _, on in
            if on { Task { await prefillAmend() } }
            else if let p = prefilled, combined == p { summary = ""; details = ""; prefilled = nil }
        }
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

    private func commit() {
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
            }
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
                                        Text(dir).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                                    }
                                }
                                Spacer(minLength: 4)
                                HStack(spacing: 4) {
                                    if f.additions > 0 { Text("+\(f.additions)").foregroundStyle(GraphPalette.addition) }
                                    if f.deletions > 0 { Text("−\(f.deletions)").foregroundStyle(GraphPalette.deletion) }
                                }
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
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
            Image(systemName: "tray.full.fill").font(.title2).foregroundStyle(GraphPalette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(stash.message).font(.headline).lineLimit(2)
                Text("\(stash.ref) · \(stash.date.graphDateTime)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            GlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    Button("Apply") {
                        let ref = stash.ref
                        Task { await store.perform("Applying stash…", success: "Stash applied") { try await $0.stashApply(ref) } }
                    }
                    .glassButtonStyle()
                    Button("Pop") {
                        let ref = stash.ref
                        store.sidebarSelection = .changes
                        Task { await store.perform("Popping stash…", success: "Stash popped") { try await $0.stashPop(ref) } }
                    }
                    .glassButtonStyle(prominent: true)
                    Button("Drop", role: .destructive) { confirmDrop = true }
                        .glassButtonStyle()
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}
