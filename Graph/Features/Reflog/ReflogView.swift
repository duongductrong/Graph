import AppKit
import SwiftUI

/// Reflog & Recovery view: browse HEAD and branch reflogs, spot unreachable commits, and recover from resets,
/// rebases, deleted branches, and dropped stashes in one click.
struct ReflogView: View {
    @Bindable var store: RepositoryStore

    @State private var selectedRef = "HEAD"
    @State private var entries: [ReflogEntry] = []
    @State private var selectedEntryID: String?
    @State private var kindFilter: ReflogActionKind? = nil
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var loadError: String?

    @State private var branchPromptTarget: ReflogEntry?
    @State private var newBranchName = ""
    @State private var hardResetTarget: ReflogEntry?

    private static let quickFilterKinds: [ReflogActionKind] = [.reset, .rebase, .checkout, .commit, .merge]

    private var availableRefs: [String] {
        var list = ["HEAD"]
        for ref in store.localBranches.sorted(by: { $0.name < $1.name }) {
            list.append(ref.name)
        }
        return list
    }

    private var filteredEntries: [ReflogEntry] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        return entries.filter { entry in
            if let kindFilter, entry.kind != kindFilter { return false }
            guard !query.isEmpty else { return true }
            return entry.sha.lowercased().contains(query)
                || entry.selector.lowercased().contains(query)
                || entry.action.lowercased().contains(query)
                || entry.commitSubject.lowercased().contains(query)
                || entry.authorName.lowercased().contains(query)
        }
    }

    private var selectedEntry: ReflogEntry? {
        guard let selectedEntryID else { return nil }
        return filteredEntries.first { $0.id == selectedEntryID }
            ?? entries.first { $0.id == selectedEntryID }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            if !store.undoStack.isEmpty {
                sessionRecoveryBar
                Divider()
            }
            contentArea
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .background(Palette.surface)
        .task(id: "\(selectedRef)|\(store.reflogRefreshToken)") {
            await loadReflog()
        }
        .onChange(of: store.localBranches) { _, branches in
            if selectedRef != "HEAD", !branches.contains(where: { $0.name == selectedRef }) {
                selectedRef = "HEAD"
            }
        }
        .alert("Create Branch from Reflog", isPresented: Binding(
            get: { branchPromptTarget != nil },
            set: { if !$0 { branchPromptTarget = nil } }
        )) {
            TextField("Branch name", text: $newBranchName)
            Button("Create & Checkout") {
                if let entry = branchPromptTarget {
                    let name = newBranchName.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
                    let sha = entry.sha
                    if !name.isEmpty {
                        Task {
                            await store.perform("Creating branch…", success: "Recovered \(entry.shortSHA) on branch \(name)") {
                                try await $0.createBranch(name, from: sha, checkout: true)
                            }
                        }
                    }
                }
                branchPromptTarget = nil
            }
            Button("Cancel", role: .cancel) { branchPromptTarget = nil }
        } message: {
            Text("Safely recovers commit \(branchPromptTarget?.shortSHA ?? "") onto a new branch without moving your current branch.")
        }
        .alert("Hard Reset to Reflog Entry?", isPresented: Binding(
            get: { hardResetTarget != nil },
            set: { if !$0 { hardResetTarget = nil } }
        )) {
            Button("Reset Hard", role: .destructive) {
                if let entry = hardResetTarget {
                    Task { await store.reset(to: entry.sha, mode: "--hard") }
                }
                hardResetTarget = nil
            }
            Button("Cancel", role: .cancel) { hardResetTarget = nil }
        } message: {
            Text("Moves the current branch to \(hardResetTarget?.shortSHA ?? "") (\(hardResetTarget?.selector ?? "")) and discards all uncommitted changes.")
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: Spacing.m) {
            Menu {
                ForEach(availableRefs, id: \.self) { ref in
                    Button {
                        selectedRef = ref
                    } label: {
                        HStack {
                            Text(ref)
                            if ref == selectedRef { Image(systemName: "checkmark") }
                        }
                    }
                }
            } label: {
                GlassMenuLabel {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: "clock.arrow.2.circlepath")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                        Text(selectedRef)
                            .appFont(.control, .medium, design: .monospaced)
                    }
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .pointingHandCursor()
            .help("Choose which ref's reflog to inspect")

            filterChips

            Spacer(minLength: Spacing.s)

            searchField

            Button {
                Task { await loadReflog() }
            } label: {
                if isLoading {
                    ProgressView().controlSize(.small).scaleEffect(0.75)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .appFont(.control)
                }
            }
            .buttonStyle(.borderless)
            .pointingHandCursor()
            .help("Refresh Reflog")
        }
        .padding(.leading, Spacing.xl)
        .padding(.trailing, Spacing.xxl)
        .padding(.vertical, Spacing.s)
        .background(Palette.surface)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    private var filterChips: some View {
        HStack(spacing: Spacing.xs) {
            filterChip(title: "All", isActive: kindFilter == nil) { kindFilter = nil }
            ForEach(Self.quickFilterKinds) { kind in
                filterChip(title: kind.label, isActive: kindFilter == kind) {
                    kindFilter = (kindFilter == kind) ? nil : kind
                }
            }
        }
    }

    private func filterChip(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .appFont(.caption, isActive ? .semibold : .medium)
                .foregroundStyle(isActive ? Palette.onFill : .secondary)
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.xs)
                .background(
                    isActive ? Palette.accent : Color.primary.opacity(0.06),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
    }

    private var searchField: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "magnifyingglass")
                .appFont(.caption)
                .foregroundStyle(.secondary)
            TextField("Filter reflog", text: $searchText)
                .textFieldStyle(.plain)
                .appFont(.control)
                .frame(width: 170)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.xs)
        .glassCapsule()
    }

    // MARK: - Session Recovery Banner

    private var sessionRecoveryBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.m) {
                Label("Recoverable", systemImage: "arrow.uturn.backward.circle.fill")
                    .appFont(.caption, .semibold)
                    .foregroundStyle(Palette.accent)

                ForEach(store.undoStack.items.reversed()) { action in
                    HStack(spacing: Spacing.s) {
                        Text(action.summary)
                            .appFont(.caption)
                            .lineLimit(1)
                        Button("Undo") {
                            Task { await store.undo(action) }
                        }
                        .glassButtonStyle(prominent: action.id == store.undoStack.latest?.id)
                        .controlSize(.small)
                        .pointingHandCursor()
                    }
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, Spacing.xs)
                    .glassCard(cornerRadius: Radius.row)
                }
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.m)
        }
        .scrollIndicators(.never)
    }

    // MARK: - Content

    @ViewBuilder
    private var contentArea: some View {
        if let loadError {
            ContentUnavailableView("Couldn't Load Reflog", systemImage: "exclamationmark.triangle",
                                   description: Text(loadError))
        } else if !isLoading && filteredEntries.isEmpty {
            ContentUnavailableView(
                entries.isEmpty ? "No Reflog Entries" : "No Matching Entries",
                systemImage: "clock.arrow.2.circlepath",
                description: Text(entries.isEmpty
                                  ? "Git records HEAD and branch movements here as you work."
                                  : "Try clearing the search query or action filter.")
            )
        } else if let selectedEntry {
            FixedTrailingSplit(
                width: Sizing.commitInspectorWidth,
                storageKey: "reflog.detailWidth"
            ) {
                entryList
            } trailing: {
                ReflogDetailPane(
                    entry: selectedEntry,
                    isOrphaned: isOrphaned(selectedEntry),
                    store: store,
                    onCreateBranch: { beginCreateBranch(from: selectedEntry) },
                    onHardReset: { hardResetTarget = selectedEntry }
                )
            }
        } else {
            entryList
        }
    }

    private var entryList: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: Spacing.xxs) {
                ForEach(filteredEntries) { entry in
                    ReflogRowView(
                        entry: entry,
                        isSelected: selectedEntryID == entry.id,
                        isOrphaned: isOrphaned(entry)
                    )
                    .onTapGesture {
                        selectedEntryID = entry.id
                    }
                    .contextMenu {
                        rowContextMenu(for: entry)
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.m)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    @ViewBuilder
    private func rowContextMenu(for entry: ReflogEntry) -> some View {
        Button("Create Branch Here…") { beginCreateBranch(from: entry) }
        Menu("Reset Current Branch Here") {
            Button("Soft (Keep Staged & Working Tree)") {
                Task { await store.reset(to: entry.sha, mode: "--soft") }
            }
            Button("Mixed (Keep Working Tree)") {
                Task { await store.reset(to: entry.sha, mode: "--mixed") }
            }
            Button("Hard (Discard All Changes)…", role: .destructive) {
                hardResetTarget = entry
            }
        }
        .disabled(store.status.branch == nil)
        Button("Check Out Commit (Detached HEAD)") {
            Task { await store.checkout(.detached(entry.sha)) }
        }
        Button("Cherry-Pick Commit") {
            let sha = entry.sha
            Task {
                await store.perform("Cherry-picking…", success: "Cherry-picked \(entry.shortSHA)") {
                    try await $0.cherryPick(sha)
                }
            }
        }
        Divider()
        if !isOrphaned(entry) {
            Button("Reveal in Commit Graph") {
                store.revealCommit(entry.sha)
            }
        }
        Button("Copy Commit SHA") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.sha, forType: .string)
            store.info("Copied \(entry.shortSHA)")
        }
    }

    // MARK: - Helpers

    private func isOrphaned(_ entry: ReflogEntry) -> Bool {
        store.history.indexByID[entry.sha] == nil
    }

    private func beginCreateBranch(from entry: ReflogEntry) {
        newBranchName = "recover-\(entry.shortSHA)"
        branchPromptTarget = entry
    }

    private func loadReflog() async {
        isLoading = true
        loadError = nil
        let ref = selectedRef
        do {
            let loaded = try await store.repo.reflog(ref: ref, limit: 250)
            guard !Task.isCancelled, ref == selectedRef else { return }
            entries = loaded
            if selectedEntryID == nil || !loaded.contains(where: { $0.id == selectedEntryID }) {
                selectedEntryID = loaded.first?.id
            }
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
            entries = []
        }
        isLoading = false
    }
}

// MARK: - Row view

private struct ReflogRowView: View {
    let entry: ReflogEntry
    let isSelected: Bool
    let isOrphaned: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Spacing.m) {
            Text(entry.selector)
                .appFont(.label, .medium, design: .monospaced)
                .foregroundStyle(isSelected ? Palette.onFill.opacity(0.9) : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 72, alignment: .leading)

            Text(entry.kind.label)
                .appFont(.micro, .semibold)
                .foregroundStyle(isSelected ? Palette.onFill : kindColor)
                .lineLimit(1)
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, Spacing.xxs)
                .background(
                    (isSelected ? Palette.onFill.opacity(0.2) : kindColor.opacity(0.14)),
                    in: Capsule()
                )
                .fixedSize()
                .frame(width: 72, alignment: .leading)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.s) {
                    Text(entry.action)
                        .appFont(.row, .medium)
                        .foregroundStyle(isSelected ? Palette.onFill : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if isOrphaned {
                        Text("Dangling")
                            .appFont(.mini, .semibold)
                            .foregroundStyle(isSelected ? Palette.onFill : Palette.warning)
                            .padding(.horizontal, Spacing.xs)
                            .padding(.vertical, 1)
                            .background(
                                (isSelected ? Palette.onFill.opacity(0.2) : Palette.warning.opacity(0.16)),
                                in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                            )
                            .fixedSize()
                            .help("This commit is not reachable from any current branch tip")
                    }
                }
                if !entry.commitSubject.isEmpty {
                    Text(entry.commitSubject)
                        .appFont(.detail)
                        .foregroundStyle(isSelected ? Palette.onFill.opacity(0.8) : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            Text(entry.shortSHA)
                .appFont(.label, design: .monospaced)
                .foregroundStyle(isSelected ? Palette.onFill.opacity(0.9) : .secondary)
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, Spacing.xxs)
                .background(
                    (isSelected ? Palette.onFill.opacity(0.15) : Color.secondary.opacity(0.10)),
                    in: RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
                )
                .fixedSize()

            Text(entry.date.compactRelativeDate())
                .appFont(.label)
                .monospacedDigit()
                .foregroundStyle(isSelected ? AnyShapeStyle(Palette.onFill.opacity(0.85)) : AnyShapeStyle(.tertiary))
                .frame(width: 36, alignment: .trailing)
                .fixedSize()
                .help(entry.date.longGraphDate)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                    .fill(Palette.accent)
            } else if hovering {
                RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
        .onHover { hovering = $0 }
    }

    private var kindColor: Color {
        switch entry.kind {
        case .reset: Palette.deletion
        case .rebase: Palette.warning
        case .commit, .amend: Palette.addition
        case .merge, .pull: Palette.modification
        case .checkout, .branch: Palette.info
        case .cherryPick, .revert: Palette.accent
        case .other: .secondary
        }
    }
}

// MARK: - Detail pane

private struct ReflogDetailPane: View {
    let entry: ReflogEntry
    let isOrphaned: Bool
    @Bindable var store: RepositoryStore
    let onCreateBranch: () -> Void
    let onHardReset: () -> Void

    @State private var files: [CommitFile] = []
    @State private var loadingFiles = false
    @State private var hoveredFile: String?

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                summaryCard
                recoveryActions
                filesSection
            }
            .padding(Spacing.xl)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .task(id: entry.sha) {
            loadingFiles = true
            files = (try? await store.loadCommitFiles(for: entry.sha)) ?? []
            loadingFiles = false
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack {
                Text(entry.selector)
                    .appFont(.control, .semibold, design: .monospaced)
                    .foregroundStyle(Palette.accent)
                Spacer()
                Text(entry.shortSHA)
                    .appFont(.label, design: .monospaced)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Text(entry.action)
                .appFont(.body, .semibold)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if !entry.commitSubject.isEmpty {
                Text(entry.commitSubject)
                    .appFont(.detail)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().opacity(0.5)

            HStack {
                Text(entry.authorName)
                    .appFont(.caption, .medium)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(entry.date.graphDateTime)
                    .appFont(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }

            if isOrphaned {
                HStack(spacing: Spacing.s) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Palette.warning)
                    Text("Unreachable commit — create a branch or reset here to recover it before Git garbage-collects it.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(Spacing.m)
                .glassCard(cornerRadius: Radius.control, tint: Palette.warning)
            }
        }
        .padding(Spacing.xl)
        .glassCard(cornerRadius: Radius.panel)
    }

    private var recoveryActions: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Recovery Actions")
                .appFont(.caption, .semibold)
                .foregroundStyle(.secondary)

            FlowLayout(spacing: Spacing.s) {
                Button("Create Branch Here…", action: onCreateBranch)
                    .glassButtonStyle(prominent: true)
                    .controlSize(.small)
                    .fixedSize()
                    .pointingHandCursor()

                if !isOrphaned {
                    Button("Reveal in Graph") {
                        store.revealCommit(entry.sha)
                    }
                    .glassButtonStyle()
                    .controlSize(.small)
                    .fixedSize()
                    .pointingHandCursor()
                }

                Menu {
                    Button("Soft Reset (Keep Staged)") {
                        Task { await store.reset(to: entry.sha, mode: "--soft") }
                    }
                    Button("Mixed Reset (Keep Working Tree)") {
                        Task { await store.reset(to: entry.sha, mode: "--mixed") }
                    }
                    Divider()
                    Button("Hard Reset (Discard Changes)…", role: .destructive, action: onHardReset)
                } label: {
                    GlassMenuLabel {
                        Text("Reset Here…").appFont(.caption, .medium)
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(store.status.branch == nil)
                .pointingHandCursor(store.status.branch != nil)

                Button("Check Out Detached") {
                    Task { await store.checkout(.detached(entry.sha)) }
                }
                .glassButtonStyle()
                .controlSize(.small)
                .fixedSize()
                .pointingHandCursor()
            }
        }
    }

    private var filesSection: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(loadingFiles ? "Changed Files" : "Changed Files (\(files.count))")
                .appFont(.caption, .semibold)
                .foregroundStyle(.secondary)

            if loadingFiles {
                ProgressView().controlSize(.small)
            } else if files.isEmpty {
                Text("No file changes in this commit.")
                    .appFont(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                LazyVStack(spacing: Spacing.xxs) {
                    ForEach(files) { file in
                        Button {
                            store.openDiff(.commit(sha: entry.sha, path: file.path))
                        } label: {
                            HStack(spacing: Spacing.m) {
                                FileStatusBadge(status: file.status)
                                Text(file.path)
                                    .appFont(.detail)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: Spacing.xs)
                                if file.additions > 0 {
                                    Text("+\(file.additions)")
                                        .appFont(.micro, design: .monospaced)
                                        .foregroundStyle(Palette.addition)
                                }
                                if file.deletions > 0 {
                                    Text("−\(file.deletions)")
                                        .appFont(.micro, design: .monospaced)
                                        .foregroundStyle(Palette.deletion)
                                }
                            }
                            .padding(.horizontal, Spacing.m)
                            .padding(.vertical, Spacing.xs)
                            .background(hoveredFile == file.id ? Color.primary.opacity(0.07) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: Radius.chip, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { hoveredFile = $0 ? file.id : (hoveredFile == file.id ? nil : hoveredFile) }
                        .pointingHandCursor()
                    }
                }
            }
        }
    }
}

// MARK: - Split

/// Two panes with a draggable divider where the trailing inspector pane keeps a fixed resizable width,
/// matching `ChangesView`'s `FixedLeadingSplit` without `HSplitView`'s AppKit hosting-view overflow.
private struct FixedTrailingSplit<Leading: View, Trailing: View>: View {
    let width: (min: CGFloat, ideal: CGFloat, max: CGFloat)
    @AppStorage private var stored: Double
    @State private var dragStart: Double?
    private let leading: Leading
    private let trailing: Trailing

    init(width: (min: CGFloat, ideal: CGFloat, max: CGFloat), storageKey: String,
         @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.width = width
        _stored = AppStorage(wrappedValue: Double(width.ideal), storageKey)
        self.leading = leading()
        self.trailing = trailing()
    }

    private var trailingWidth: CGFloat { min(width.max, max(width.min, CGFloat(stored))) }

    var body: some View {
        HStack(spacing: 0) {
            leading
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            handle
                .zIndex(1)
            trailing
                .frame(width: trailingWidth)
                .frame(maxHeight: .infinity)
                .clipped()
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
    }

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
                                let start = dragStart ?? Double(trailingWidth)
                                dragStart = start
                                // Dragging left widens the trailing pane; dragging right narrows it.
                                let next = min(Double(width.max), max(Double(width.min), start - drag.translation.width))
                                if next != stored { stored = next }
                            }
                            .onEnded { _ in dragStart = nil }
                    )
            }
    }
}
