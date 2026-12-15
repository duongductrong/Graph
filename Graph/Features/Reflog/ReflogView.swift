import AppKit
import SwiftUI

/// Reflog & Recovery view: browse HEAD and branch reflogs, spot unreachable commits, and recover from resets,
/// rebases, deleted branches, and dropped stashes in one click.
struct ReflogView: View {
    @Bindable var store: RepositoryStore

    @State private var loadGeneration = 0
    /// Only for loads someone is waiting on: background refreshes stay quiet.
    @State private var showsProgress = false
    @State private var loadError: String?

    @State private var branchPromptTarget: ReflogEntry?
    @State private var newBranchName = ""
    @State private var hardResetTarget: ReflogEntry?
    @State private var hoveredKind: String?

    static let pageSize = 500
    private static let quickFilterKinds: [ReflogActionKind] = [.reset, .rebase, .checkout, .commit, .merge]

    private var session: ReflogSessionState { store.sessionState.reflog }

    private var hasLoaded: Bool { session.loadedLimit > 0 }
    /// git returned as many as were asked for, and no bigger request is pending.
    private var hasOlderEntries: Bool { hasLoaded && session.limit == session.loadedLimit && session.entries.count >= session.loadedLimit }

    private var selectedEntry: ReflogEntry? {
        guard let selectedEntryID = session.selectedEntryID else { return nil }
        return session.entries.first { $0.id == selectedEntryID }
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
            if loadError == nil, hasLoaded, session.entries.count >= session.loadedLimit {
                Divider()
                olderEntriesBar
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .background(Palette.surface)
        .task(id: "\(store.id)|\(session.selectedRef)|\(session.limit)|\(store.reflogRefreshToken)") {
            // If cached entries already cover this ref, limit and refresh token, render immediately without calling git.
            if session.loadedLimit >= session.limit && session.cachedRefreshToken == store.reflogRefreshToken {
                showsProgress = false
                loadError = nil
                return
            }
            showsProgress = session.loadedLimit == 0
            await loadReflog()
        }
        .onChange(of: store.localBranches) { _, branches in
            if session.selectedRef != "HEAD", !branches.contains(where: { $0.name == session.selectedRef }) {
                select(ref: "HEAD")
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
            RefNameMenu(names: store.sidebarRefs.reflogNames, selected: session.selectedRef, pick: select(ref:)) {
                GlassMenuLabel {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: "clock.arrow.2.circlepath")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                        Text(session.selectedRef)
                            .appFont(.control, .medium, design: .monospaced)
                    }
                }
            }
            .buttonStyle(.plain)
            .fixedSize()
            .pointingHandCursor()
            .help("Choose which ref's reflog to inspect")

            filterChips

            Spacer(minLength: Spacing.s)

            searchField

            Button {
                showsProgress = true
                session.reachabilityInputs = nil
                Task { await loadReflog() }
            } label: {
                Group {
                    if showsProgress {
                        ProgressView().controlSize(.mini).scaleEffect(0.75)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .appFont(.caption, .medium)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 26, height: 26)
                .glassCapsule(interactive: true)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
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
        HStack(spacing: Spacing.xxs) {
            filterChip(id: "all", title: "All", isActive: session.kindFilter == nil) { session.kindFilter = nil }
            ForEach(Self.quickFilterKinds) { kind in
                filterChip(id: kind.id, title: kind.label, isActive: session.kindFilter == kind) {
                    session.kindFilter = (session.kindFilter == kind) ? nil : kind
                }
            }
        }
        .padding(Spacing.xxs)
        .frame(height: 26)
        .background(Palette.subtleFill, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.subtleStroke, lineWidth: 0.5))
    }

    private func filterChip(id: String, title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        let isHovered = hoveredKind == id
        return Button(action: action) {
            Text(title)
                .appFont(.caption, isActive ? .semibold : .medium)
                .foregroundStyle(isActive ? .primary : (isHovered ? .primary : .secondary))
                .padding(.horizontal, Spacing.m)
                .frame(height: 22)
                .background(
                    isActive
                        ? Palette.subtleActiveFill
                        : (isHovered ? Palette.subtleHoverFill : Color.clear),
                    in: Capsule()
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hoveredKind = $0 ? id : (hoveredKind == id ? nil : hoveredKind) }
        .pointingHandCursor()
    }

    private var searchField: some View {
        @Bindable var reflogSession = session
        return HStack(spacing: Spacing.s) {
            Image(systemName: "magnifyingglass")
                .appFont(.caption)
                .foregroundStyle(.secondary)
            TextField("Filter reflog", text: $reflogSession.searchText)
                .textFieldStyle(.plain)
                .appFont(.control)
                .frame(width: 170)
            if !reflogSession.searchText.isEmpty {
                Button { reflogSession.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
            }
        }
        .padding(.horizontal, Spacing.l)
        .frame(height: 26)
        .glassCapsule()
    }

    // MARK: - Session Recovery Banner

    private var sessionRecoveryBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.m) {
                Label("Recoverable", systemImage: "arrow.uturn.backward.circle")
                    .appFont(.caption, .semibold)
                    .foregroundStyle(.secondary)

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
                    .padding(.leading, Spacing.l)
                    .padding(.trailing, Spacing.xs)
                    .padding(.vertical, Spacing.xs)
                    .background(Palette.subtleFill, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).strokeBorder(Palette.subtleStroke, lineWidth: 0.5))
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
        let rows = session.listCache.rows(of: session.entries, kind: session.kindFilter, query: session.searchText)
        if let loadError {
            ContentUnavailableView("Couldn't Load Reflog", systemImage: "exclamationmark.triangle",
                                   description: Text(loadError))
        } else if hasLoaded && rows.isEmpty {
            ContentUnavailableView(
                session.entries.isEmpty ? "No Reflog Entries" : "No Matching Entries",
                systemImage: "clock.arrow.2.circlepath",
                description: Text(session.entries.isEmpty
                                  ? "Git records HEAD and branch movements here as you work."
                                  : "Try clearing the search query or action filter.")
            )
        } else if let selectedEntry {
            FixedTrailingSplit(
                width: Sizing.commitInspectorWidth,
                storageKey: "reflog.detailWidth"
            ) {
                entryList(rows)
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
            entryList(rows)
        }
    }

    private func entryList(_ rows: [ReflogEntry]) -> some View {
        @Bindable var reflogSession = session
        return ReflogEntryList(
            repoID: store.id,
            scrollOffset: reflogSession.scroll,
            ref: reflogSession.selectedRef,
            entries: rows,
            version: reflogSession.listCache.version,
            unreachable: reflogSession.unreachable,
            selection: $reflogSession.selectedEntryID,
            canReset: store.status.branch != nil,
            actions: listActions,
            onNearEnd: loadOlder
        )
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var olderEntriesBar: some View {
        HStack(spacing: Spacing.m) {
            Text("Showing the newest \(session.entries.count) entries")
                .appFont(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: Spacing.s)
            Button("Load Older", action: loadOlder)
                .glassButtonStyle()
                .controlSize(.small)
                .disabled(!hasOlderEntries)
                .pointingHandCursor(hasOlderEntries)
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.s)
    }

    private var listActions: ReflogListActions {
        ReflogListActions(
            createBranch: { beginCreateBranch(from: $0) },
            reset: { entry, mode in
                if mode == "--hard" { hardResetTarget = entry }
                else { Task { await store.reset(to: entry.sha, mode: mode) } }
            },
            checkout: { entry in Task { await store.checkout(.detached(entry.sha)) } },
            cherryPick: { entry in
                Task {
                    await store.perform("Cherry-picking…", success: "Cherry-picked \(entry.shortSHA)") {
                        try await $0.cherryPick(entry.sha)
                    }
                }
            },
            reveal: { store.revealCommit($0.sha) },
            copySHA: { entry in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.sha, forType: .string)
                store.info("Copied \(entry.shortSHA)")
            }
        )
    }

    // MARK: - Helpers

    private func isOrphaned(_ entry: ReflogEntry) -> Bool {
        session.unreachable.contains(entry.sha)
    }

    private func beginCreateBranch(from entry: ReflogEntry) {
        newBranchName = "recover-\(entry.shortSHA)"
        branchPromptTarget = entry
    }

    private func select(ref: String) {
        guard ref != session.selectedRef else { return }
        session.selectedRef = ref
        session.limit = Self.pageSize
        session.loadedLimit = 0
        session.cachedRefreshToken = -1
        session.entries = []
        session.unreachable = []
        session.reachabilityInputs = nil
        session.selectedEntryID = nil
        session.scroll.y = 0
        showsProgress = true
    }

    private func loadOlder() {
        guard hasOlderEntries else { return }
        showsProgress = true
        session.limit += Self.pageSize
    }

    private func loadReflog() async {
        loadGeneration += 1
        let generation = loadGeneration
        let targetSession = session
        let ref = targetSession.selectedRef, requested = targetSession.limit
        let token = store.reflogRefreshToken
        do {
            let loaded = try await store.repo.reflog(ref: ref, limit: requested)
            guard !Task.isCancelled, generation == loadGeneration, ref == targetSession.selectedRef else { return }
            loadError = nil
            if targetSession.entries != loaded { targetSession.entries = loaded }
            targetSession.loadedLimit = requested
            targetSession.cachedRefreshToken = token
            if targetSession.selectedEntryID == nil || !loaded.contains(where: { $0.id == targetSession.selectedEntryID }) {
                targetSession.selectedEntryID = loaded.first?.id
            }
            showsProgress = false
            await refreshUnreachable(of: loaded, generation: generation, targetSession: targetSession)
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            loadError = error.localizedDescription
            targetSession.entries = []
            targetSession.loadedLimit = 0
            targetSession.cachedRefreshToken = -1
            targetSession.reachabilityInputs = nil
            showsProgress = false
        }
    }

    /// Runs after the list is on screen: on a big repository without a commit-graph this walk takes far longer
    /// than reading the reflog, so it is also skipped while nothing that decides reachability has moved.
    private func refreshUnreachable(of loaded: [ReflogEntry], generation: Int, targetSession: ReflogSessionState) async {
        let inputs = ReflogReachabilityInputs(shas: Set(loaded.map(\.sha)), refs: store.refs, head: store.headSHA,
                                              stashes: store.stashes, worktrees: store.worktrees)
        guard inputs != targetSession.reachabilityInputs else { return }
        // On failure the list is still right; only the "Dangling" tags are missing or old.
        guard let dangling = try? await store.repo.unreachableCommits(among: Array(inputs.shas)),
              !Task.isCancelled, generation == loadGeneration else { return }
        targetSession.reachabilityInputs = inputs
        if targetSession.unreachable != dangling { targetSession.unreachable = dangling }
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
    @State private var copied = false
    @State private var isCopyHovered = false

    /// The summary and actions stay put; the file list takes the rest and scrolls on its own, so it can recycle rows.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Spacing.xxl) {
                summarySection
                Divider().opacity(0.6)
                recoveryActions
                Divider().opacity(0.6)
                filesHeader
            }
            .padding([.horizontal, .top], Spacing.huge)
            .padding(.bottom, Spacing.s)

            ReflogFileList(files: files) { path in
                store.openDiff(.commit(sha: entry.sha, path: path))
            }
            .padding(.horizontal, Spacing.m)
            .padding(.bottom, Spacing.s)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: entry.sha) {
            // A cached commit swaps in place: no spinner while arrowing through entries already seen.
            if let cached = store.cachedCommitFiles(for: entry.sha) {
                files = cached
                loadingFiles = false
                return
            }
            loadingFiles = true
            files = []
            let loaded = (try? await store.loadCommitFiles(for: entry.sha)) ?? []
            guard !Task.isCancelled else { return }
            files = loaded
            loadingFiles = false
        }
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            HStack(spacing: Spacing.s) {
                Text(entry.selector)
                    .appFont(.caption, .semibold, design: .monospaced)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, Spacing.xxs)
                    .background(Palette.subtleFill, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.subtleStroke, lineWidth: 0.5))
                Spacer()
                HStack(spacing: Spacing.xs) {
                    Text(entry.shortSHA)
                        .appFont(.caption, .medium, design: .monospaced)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(entry.sha, forType: .string)
                        withAnimation(.easeOut(duration: 0.15)) { copied = true }
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            withAnimation(.easeOut(duration: 0.15)) { copied = false }
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .appFont(.micro, .medium)
                            .foregroundStyle(copied ? Palette.positive : (isCopyHovered ? .primary : .secondary))
                            .frame(width: 20, height: 20)
                            .background(isCopyHovered ? Palette.subtleHoverFill : .clear,
                                        in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isCopyHovered = $0 }
                    .pointingHandCursor()
                    .help("Copy commit SHA")
                }
            }

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(entry.action)
                    .appFont(.subtitle, .semibold)
                    .lineLimit(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                if !entry.commitSubject.isEmpty {
                    Text(entry.commitSubject)
                        .appFont(.row)
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: Spacing.s) {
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
                HStack(alignment: .top, spacing: Spacing.m) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(Palette.warning)
                        .padding(.top, 1)
                    Text("Unreachable commit — create a branch or reset here to recover it before Git garbage-collects it.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Palette.warning.opacity(0.28), lineWidth: 0.5))
            }
        }
    }

    private var recoveryActions: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Recovery Actions")
                .appFont(.detail, .semibold)
                .foregroundStyle(.secondary)

            GlassGroup(spacing: Spacing.s) {
                VStack(spacing: Spacing.s) {
                    HStack(spacing: Spacing.s) {
                        Button(action: onCreateBranch) {
                            Text("Create Branch…")
                                .frame(maxWidth: .infinity)
                        }
                        .glassButtonStyle(prominent: isOrphaned)
                        .controlSize(.small)
                        .pointingHandCursor()

                        if !isOrphaned {
                            Button {
                                store.revealCommit(entry.sha)
                            } label: {
                                Text("Reveal in Graph")
                                    .frame(maxWidth: .infinity)
                            }
                            .glassButtonStyle()
                            .controlSize(.small)
                            .pointingHandCursor()
                        }
                    }

                    HStack(spacing: Spacing.s) {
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
                                Text("Reset Here…")
                                    .appFont(.caption, .medium)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .disabled(store.status.branch == nil)
                        .pointingHandCursor(store.status.branch != nil)

                        Button {
                            Task { await store.checkout(.detached(entry.sha)) }
                        } label: {
                            Text("Check Out Detached")
                                .frame(maxWidth: .infinity)
                        }
                        .glassButtonStyle()
                        .controlSize(.small)
                        .pointingHandCursor()
                    }
                }
            }
        }
    }

    private var filesHeader: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(loadingFiles ? "Changed Files" : "Changed Files (\(files.count))")
                .appFont(.detail, .semibold)
                .foregroundStyle(.secondary)

            if loadingFiles {
                ProgressView().controlSize(.small)
            } else if files.isEmpty {
                Text("No file changes in this commit.")
                    .appFont(.caption)
                    .foregroundStyle(.tertiary)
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
