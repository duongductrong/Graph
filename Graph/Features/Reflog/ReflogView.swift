import AppKit
import SwiftUI

/// Reflog & Recovery view: browse HEAD and branch reflogs, spot unreachable commits, and recover from resets,
/// rebases, deleted branches, and dropped stashes in one click.
struct ReflogView: View {
    @Bindable var store: RepositoryStore

    @Environment(\.appearance) private var appearance
    @State private var loadGeneration = 0
    /// Only for loads someone is waiting on: background refreshes stay quiet.
    @State private var showsProgress = false
    @State private var loadError: String?

    @State private var branchPromptTarget: ReflogEntry?
    @State private var newBranchName = ""
    @State private var hardResetTarget: ReflogEntry?
    @State private var detachTarget: ReflogEntry?
    @State private var publishedResetTarget: (entry: ReflogEntry, mode: String)?

    static let pageSize = 500
    private static let quickFilterKinds: [ReflogActionKind] = [.reset, .rebase, .checkout, .commit, .merge]

    private var session: ReflogSessionState { store.sessionState.reflog }

    private var availableRefs: [String] {
        var list = ["HEAD"]
        for ref in store.localBranches.sorted(by: { $0.name < $1.name }) {
            list.append(ref.name)
        }
        return list
    }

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
        .alert("Reset Published Branch?", isPresented: Binding(
            get: { publishedResetTarget != nil },
            set: { if !$0 { publishedResetTarget = nil } }
        )) {
            Button("Reset Branch", role: .destructive) {
                if let target = publishedResetTarget {
                    Task { await store.reset(to: target.entry.sha, mode: target.mode) }
                }
                publishedResetTarget = nil
            }
            Button("Cancel", role: .cancel) { publishedResetTarget = nil }
        } message: {
            let modeLabel = publishedResetTarget?.mode == "--soft" ? "Soft" : "Mixed"
            Text("\(modeLabel) reset moves the published branch to \(publishedResetTarget?.entry.shortSHA ?? ""), rewriting pushed history. Pushing afterward will require a force push.")
        }
        .alert("Check Out Commit?", isPresented: Binding(
            get: { detachTarget != nil },
            set: { if !$0 { detachTarget = nil } }
        )) {
            Button("Check Out") {
                if let entry = detachTarget {
                    Task { await store.checkout(.detached(entry.sha)) }
                }
                detachTarget = nil
            }
            Button("Cancel", role: .cancel) { detachTarget = nil }
        } message: {
            Text("This detaches HEAD at \(detachTarget?.shortSHA ?? ""). Commits you make there belong to no branch until you create one.")
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: Spacing.m) {
            Menu {
                ForEach(availableRefs, id: \.self) { ref in
                    Button {
                        select(ref: ref)
                    } label: {
                        HStack {
                            Text(ref)
                            if ref == session.selectedRef { Image(systemName: "checkmark") }
                        }
                    }
                }
            } label: {
                GlassMenuLabel {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: "clock.arrow.2.circlepath")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                        Text(session.selectedRef)
                            .appFont(.control, .medium, design: .monospaced)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 220)
                    }
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .pointingHandCursor()
            .help("Inspecting reflog for \(session.selectedRef)")

            filterChips

            Spacer(minLength: Spacing.s)

            searchField

            Button {
                showsProgress = true
                session.reachabilityInputs = nil
                Task { await loadReflog() }
            } label: {
                if showsProgress {
                    ProgressView().controlSize(.small).scaleEffect(0.75)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .appFont(.control)
                }
            }
            .buttonStyle(.borderless)
            .pointingHandCursor()
            .help("Refresh Reflog")
            .accessibilityLabel("Refresh Reflog")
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
            filterChip(title: "All", isActive: session.kindFilter == nil) { session.kindFilter = nil }
            ForEach(Self.quickFilterKinds) { kind in
                filterChip(title: kind.label, isActive: session.kindFilter == kind) {
                    session.kindFilter = (session.kindFilter == kind) ? nil : kind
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
                .accessibilityLabel("Clear reflog filter")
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
                    uiScale: CGFloat(appearance.uiScale),
                    store: store,
                    onCreateBranch: { beginCreateBranch(from: selectedEntry) },
                    onReset: { mode in requestNonHardReset(entry: selectedEntry, mode: mode) },
                    onHardReset: { hardResetTarget = selectedEntry },
                    onCheckoutDetached: { detachTarget = selectedEntry }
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
            uiScale: CGFloat(appearance.uiScale),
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
                else { requestNonHardReset(entry: entry, mode: mode) }
            },
            checkout: { entry in detachTarget = entry },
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

    private func requestNonHardReset(entry: ReflogEntry, mode: String) {
        Task {
            if (try? await store.repo.isHeadPublished()) == true {
                publishedResetTarget = (entry, mode)
            } else {
                await store.reset(to: entry.sha, mode: mode)
            }
        }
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
    let uiScale: CGFloat
    @Bindable var store: RepositoryStore
    let onCreateBranch: () -> Void
    let onReset: (_ mode: String) -> Void
    let onHardReset: () -> Void
    let onCheckoutDetached: () -> Void

    @State private var files: [CommitFile] = []
    @State private var loadingFiles = false
    @State private var filesError: String?
    @State private var reloadFilesToken = 0

    /// The summary and actions stay put; the file list takes the rest and scrolls on its own, so it can recycle rows.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                summaryCard
                recoveryActions
                filesHeader
            }
            .padding([.horizontal, .top], Spacing.xl)
            .padding(.bottom, Spacing.s)

            ReflogFileList(files: files, uiScale: uiScale) { path in
                store.openDiff(.commit(sha: entry.sha, path: path))
            }
            .padding(.horizontal, Spacing.s)
            .padding(.bottom, Spacing.s)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: "\(entry.sha)|\(reloadFilesToken)") {
            // A cached commit swaps in place: no spinner while arrowing through entries already seen.
            if reloadFilesToken == 0, let cached = store.cachedCommitFiles(for: entry.sha) {
                files = cached
                filesError = nil
                loadingFiles = false
                return
            }
            loadingFiles = true
            filesError = nil
            files = []
            do {
                let loaded = try await store.loadCommitFiles(for: entry.sha)
                guard !Task.isCancelled else { return }
                files = loaded
                loadingFiles = false
            } catch {
                guard !Task.isCancelled else { return }
                filesError = error.localizedDescription
                loadingFiles = false
            }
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
                .lineLimit(4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if !entry.commitSubject.isEmpty {
                Text(entry.commitSubject)
                    .appFont(.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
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
                .glassCard(cornerRadius: Radius.control)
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

            GlassGroup(spacing: Spacing.s) {
                FlowLayout(spacing: Spacing.s, balanced: true) {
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
                            onReset("--soft")
                        }
                        Button("Mixed Reset (Keep Working Tree)") {
                            onReset("--mixed")
                        }
                        Divider()
                        Button("Hard Reset (Discard Changes)…", role: .destructive, action: onHardReset)
                    } label: {
                        GlassMenuLabel {
                            Text("Reset Here…").appFont(.caption)
                        }
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(store.status.branch == nil)
                    .pointingHandCursor(store.status.branch != nil)

                    Button("Check Out Detached…", action: onCheckoutDetached)
                        .glassButtonStyle()
                        .controlSize(.small)
                        .fixedSize()
                        .pointingHandCursor()
                }
            }
        }
    }

    private var filesHeader: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(loadingFiles || filesError != nil ? "Changed Files" : "Changed Files (\(files.count))")
                .appFont(.caption, .semibold)
                .foregroundStyle(.secondary)

            if loadingFiles {
                ProgressView().controlSize(.small)
            } else if let filesError {
                HStack(spacing: Spacing.s) {
                    Text(filesError)
                        .appFont(.caption)
                        .foregroundStyle(Palette.critical)
                        .lineLimit(2)
                    Button("Retry") { reloadFilesToken &+= 1 }
                        .glassButtonStyle()
                        .controlSize(.small)
                        .pointingHandCursor()
                }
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
