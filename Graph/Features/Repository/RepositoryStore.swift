import Foundation
import SwiftUI
import AppKit
import Observation

enum SidebarItem: Hashable {
    case changes
    case history
    case conflicts
    case reflog
    case branch(GitRef)
    case tag(GitRef)
    case stash(Stash)
}

extension SidebarItem {
    /// ⌘-digit that opens a workspace row. The View menu and the sidebar's keycaps both read it.
    var shortcutDigit: Character? {
        switch self {
        case .history: "1"
        case .changes: "2"
        case .conflicts: "3"
        case .reflog: "4"
        case .branch, .tag, .stash: nil
        }
    }
}

struct Toast: Identifiable, Equatable {
    enum Kind { case info, success, error }
    let id = UUID()
    let kind: Kind
    let message: String
    var actions: [ToastAction] = []
    /// Raw git output behind `message`.
    var details: String? = nil
    var remote: GitRemote? = nil
    var url: String? = nil
    var retry: (@MainActor () async -> Void)? = nil

    static func == (lhs: Toast, rhs: Toast) -> Bool { lhs.id == rhs.id }
}

/// Something `checkout` can switch to.
enum CheckoutTarget: Equatable, Sendable {
    case local(String)
    case remote(String)       // e.g. origin/feature → new local tracking branch
    case detached(String)     // commit SHA

    var label: String {
        switch self {
        case .local(let n), .remote(let n): n
        case .detached(let sha): String(sha.prefix(8))
        }
    }
}

extension CheckoutTarget {
    var isDetached: Bool { if case .detached = self { true } else { false } }
}

enum RepoActionSheet: String, Identifiable {
    /// The Open Repository dialog shown for ⌘T / the tab strip's + button.
    case open
    case clone
    case create
    var id: String { rawValue }
}

enum RemoteEditorMode: Identifiable, Equatable {
    case add(suggestedName: String)
    case edit(GitRemote)

    var id: String {
        switch self {
        case .add(let name): "add:\(name)"
        case .edit(let remote): "edit:\(remote.name)"
        }
    }
}

/// Main state for one open repository window.
@MainActor
@Observable
final class RepositoryStore {
    let repo: GitRepository
    /// View-independent UI state & caches for this tab (scroll positions, drafts, selections, LRU diffs, reflog cache).
    @ObservationIgnored let sessionState = RepositorySessionState()

    var commits: [Commit] = [] {
        didSet { refreshHasSelectedCommit() }
    }
    /// Row models for `commits`, derived off the main thread by `reloadCommits()`. Lives here, not in the view,
    /// so switching tabs never recomputes lane layout or date strings.
    private(set) var history = HistoryModel.empty {
        didSet { refreshHasSelectedCommit() }
    }
    /// Bumped whenever `history` is replaced; views key `onChange` on it instead of comparing the model.
    private(set) var historyVersion = 0
    private var commitsReloadGeneration = 0
    /// Pre-sorted & grouped refs for the sidebar, derived off the main thread by `reload()`.
    private(set) var sidebarRefs = SidebarRefIndex.empty
    /// Bumped whenever `sidebarRefs` changes; the sidebar keys updates on it instead of diffing `[GitRef]`.
    private(set) var sidebarRefsVersion = 0
    /// Bumped whenever `stashes` changes.
    private(set) var stashesVersion = 0
    @ObservationIgnored private var skipNextSidebarIndexBuild = false
    var refs: [GitRef] = [] {
        didSet {
            if !skipNextSidebarIndexBuild {
                sidebarRefs = SidebarRefIndex.build(refs: refs, remotes: remotes)
            }
            sidebarRefsVersion &+= 1
        }
    }
    var remotes: [GitRemote] = [] {
        didSet {
            if !skipNextSidebarIndexBuild {
                sidebarRefs = SidebarRefIndex.build(refs: refs, remotes: remotes)
            }
            sidebarRefsVersion &+= 1
        }
    }
    var stashes: [Stash] = [] {
        didSet { stashesVersion &+= 1 }
    }
    var worktrees: [GitWorktree] = [] {
        didSet { worktreesVersion &+= 1 }
    }
    /// Bumped whenever `worktrees` changes.
    private(set) var worktreesVersion = 0
    /// Bumped when linked worktrees should re-check dirty status (worktree list changed or manual refresh).
    private(set) var worktreeCheckVersion = 0
    /// Uncommitted-changes flag per linked worktree path, filled lazily by `checkWorktreeChanges`.
    var worktreeDirty: [String: Bool] = [:]
    @ObservationIgnored var worktreeCheck: Task<Void, Never>?
    var submodules: [GitSubmodule] = [] {
        didSet { submodulesVersion &+= 1 }
    }
    /// Bumped whenever `submodules` changes.
    private(set) var submodulesVersion = 0
    var status = WorkingTreeStatus()
    var headSHA: String?
    /// The window's tabs, for opening worktrees and keeping tabs of the same repository in step.
    @ObservationIgnored weak var workspace: WorkspaceStore?

    var sidebarSelection: SidebarItem? = .history
    var selectedCommitID: String? {
        didSet { refreshHasSelectedCommit() }
    }
    /// Whether `selectedCommit` resolves. Views that only need to know *whether* something is selected (the inspector
    /// presentation, menu enablement) read this instead of `selectedCommitID`: it changes on nil ↔ commit only, so
    /// moving the selection from one commit to the next does not re-evaluate them.
    private(set) var hasSelectedCommit = false
    /// Optional second commit chosen via ⌘-click in the graph for comparing two commits.
    var secondarySelectedCommitID: String?
    var showCommitInspector = false
    /// Lane colour of the selected commit, published by the history view for the inspector.
    var selectedCommitAccent: Color = Palette.accent
    var showNewBranchPopover = false
    /// Lives on the store (not the toolbar's `@State`) so a half-typed name doesn't follow you to another tab.
    var newBranchDraft = ""
    var showRepoSwitcher = false
    var showBranchSwitcher = false
    var activeRepoSheet: RepoActionSheet? = nil
    var remoteEditor: RemoteEditorMode? = nil
    var worktreeEditor: WorktreeEditorMode? = nil
    var submoduleEditor: SubmoduleEditorMode? = nil
    var stashSheetRequest: StashSheetRequest? = nil
    var interactiveRebaseRequest: InteractiveRebaseRequest? = nil
    var rebaseOntoRequest: RebaseOntoRequest? = nil
    var sshKeyRequest: SSHKeyRequest? = nil
    var accountRequest: AccountRequest? = nil
    var focusSearchToken = 0
    var focusDiffFindToken = 0
    var focusSidebarFilterToken = 0
    var focusCommitSummaryToken = 0
    var toggleAmendToken = 0
    var jumpToHeadToken = 0
    var showRemoteBranches = HistorySettings.showsRemoteBranches()
    var branchFilter: String? = nil        // nil = show all
    var historySearch = HistorySearchQuery()
    /// Convenience alias for `historySearch.text` used by search bindings and tests.
    var searchText: String {
        get { historySearch.text }
        set {
            guard historySearch.text != newValue else { return }
            historySearch.text = newValue
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                historySearch.fullHistoryInQuickMode = false
            }
            scheduleHistorySearch()
        }
    }
    /// Non-nil when a server-side `git log` search is active.
    private(set) var serverSearchHistory: HistoryModel? = nil {
        didSet { refreshHasSelectedCommit() }
    }
    private(set) var serverSearchCommits: [Commit] = [] {
        didSet { refreshHasSelectedCommit() }
    }
    private(set) var serverSearchVersion = 0
    private(set) var isSearchingHistory = false
    private(set) var historySearchError: String? = nil
    private(set) var activeServerQuery: HistorySearchQuery? = nil
    @ObservationIgnored private var historySearchTask: Task<Void, Never>?
    @ObservationIgnored private var historySearchGeneration = 0

    enum ToolbarAction: Hashable {
        case fetch, pull, push, stash, newBranch, refresh
    }

    var isLoading = false
    /// False until the first `reload()` finishes, so a store created ahead of its first visit shows a loading
    /// state (not "No Commits") and the workspace knows it still owes the tab a load.
    private(set) var hasLoadedOnce = false
    /// Set when something outside the app may have changed the repository while this tab was in the background.
    var needsRefresh = false
    private(set) var lastLoadedAt: Date?
    private(set) var lastFetchedAt: Date?
    var busyOperation: String?             // "Checking out…" etc. (non-toolbar operations shown in the center pill)
    private var runningToolbarActions: [ToolbarAction: Int] = [:]
    var toast: Toast?
    /// Fetch, pull and push while they run: progress, log and Cancel. At most one per action.
    private(set) var remoteOperations: [ToolbarAction: RemoteOperation] = [:]
    /// The log of the last fetch, pull or push, for "Show Log" after it ended.
    private(set) var lastRemoteLog: RemoteOperationLog?
    var remoteLogSheet: RemoteOperationLog?
    /// The toolbar button whose progress popover is open.
    var remoteOperationPopover: ToolbarAction?

    func isRunning(_ action: ToolbarAction) -> Bool {
        (runningToolbarActions[action] ?? 0) > 0
    }

    var isBusy: Bool {
        busyOperation != nil || !runningToolbarActions.isEmpty
    }

    private func beginToolbarAction(_ action: ToolbarAction) {
        runningToolbarActions[action, default: 0] += 1
    }

    private func endToolbarAction(_ action: ToolbarAction) {
        let remaining = (runningToolbarActions[action] ?? 1) - 1
        if remaining > 0 {
            runningToolbarActions[action] = remaining
        } else {
            runningToolbarActions.removeValue(forKey: action)
        }
    }

    /// Diff window request (opened from history / changes).
    var diffRequest: DiffSource?
    /// Whether the next standalone diff window opens with Blame annotations active.
    var diffRequestShowBlame = false
    /// Multi-file comparison window request (opened from history / sidebar).
    var compareRequest: CompareRequest?

    /// Checkout that failed because of local changes; drives the "Stash & Checkout" dialog.
    var pendingStashCheckout: CheckoutTarget?
    /// Drives the "Force push with lease?" confirmation (toolbar menu, Repository menu).
    var confirmForcePush = false
    /// Set when "Undo Last Commit" hits a commit that is already on a remote; drives the warning dialog.
    var confirmUndoPublishedCommit = false
    /// Bumped whenever external file-system edits or status refreshes may have changed working-tree content,
    /// even when a file's line counts stayed identical.
    private(set) var workingTreeVersion = 0
    @ObservationIgnored private var watcher: RepositoryWatcher?
    @ObservationIgnored private var watcherSetupTask: Task<Void, Never>?
    @ObservationIgnored private var isWatchingRequested = false
    @ObservationIgnored private var pendingWatchScope: RepositoryWatcher.ChangeScope?
    @ObservationIgnored private var watcherSuppressionCount = 0
    @ObservationIgnored private var watcherSuppressedUntil: ContinuousClock.Instant?
    @ObservationIgnored private var isRefreshingStatus = false
    @ObservationIgnored private var cachedGitDirs: (gitDir: URL, commonDir: URL)?
    @ObservationIgnored private var lastMetadataFingerprint: GitRepository.MetadataFingerprint?
    @ObservationIgnored private var focusRevalidateTask: Task<Void, Never>?
    @ObservationIgnored private var windowResignedAt: ContinuousClock.Instant?
    /// Minimum time away before window focus runs a fallback `git status` when metadata timestamps did not change.
    static let focusStatusRecheckInterval = Duration.seconds(5)
    /// Delay after window activation before running focus revalidation so the activation frame paints unblocked.
    static let focusRevalidateDelay = Duration.milliseconds(120)

    /// Message of the commit that was just undone; the commit composer consumes it.
    var restoredCommitMessage: String?
    /// Recoverable destructive operations performed in this session (reset, rebase, branch delete, stash drop).
    private(set) var undoStack = UndoStack()
    /// For extensions in other files (drag and drop): records a recoverable action.
    func recordUndo(_ action: UndoableAction) { undoStack.push(action) }
    /// Bumped whenever refs/HEAD change so ReflogView refreshes automatically.
    private(set) var reflogRefreshToken = 0

    @ObservationIgnored private var commitFilesCache: [String: [CommitFile]] = [:]
    @ObservationIgnored private var commitFilesOrder: [String] = []
    private static let commitFilesCacheLimit = 64
    @ObservationIgnored private var lastCommitFilesRequest: ContinuousClock.Instant?
    /// Requests closer together than this mean the selection is being skimmed (a held arrow key).
    private static let commitFilesSkimInterval = Duration.milliseconds(150)
    /// How long a skimmed commit must stay selected before git is started for it. Longer than a key repeat.
    private static let commitFilesSkimDelay = Duration.milliseconds(100)

    init(repo: GitRepository) {
        self.repo = repo
    }

    private func refreshHasSelectedCommit() {
        let resolved = selectedCommit != nil
        if resolved != hasSelectedCommit { hasSelectedCommit = resolved }
    }

    func cachedCommitFiles(for sha: String) -> [CommitFile]? {
        commitFilesCache[sha]
    }

    /// A single selection loads at once. While skimming, the caller is expected to cancel the previous request,
    /// which then ends during the delay without ever starting git.
    func loadCommitFiles(for sha: String) async throws -> [CommitFile] {
        let now = ContinuousClock.now
        let isSkimming = lastCommitFilesRequest.map { now - $0 < Self.commitFilesSkimInterval } ?? false
        lastCommitFilesRequest = now
        if let cached = commitFilesCache[sha] {
            return cached
        }
        if isSkimming { try await Task.sleep(for: Self.commitFilesSkimDelay) }
        let result = try await repo.commitFiles(sha)
        // Cached even if the caller has moved on: the work is done and the user may come back.
        if commitFilesCache[sha] == nil {
            commitFilesOrder.append(sha)
            if commitFilesOrder.count > Self.commitFilesCacheLimit {
                let evicted = commitFilesOrder.removeFirst()
                commitFilesCache.removeValue(forKey: evicted)
            }
        }
        commitFilesCache[sha] = result
        try Task.checkCancellation()
        return result
    }

    var name: String { repo.name }
    var localBranches: [GitRef] { refs.filter { $0.kind == .localBranch } }
    var remoteBranches: [GitRef] { refs.filter { $0.kind == .remoteBranch } }
    var tags: [GitRef] { refs.filter { $0.kind == .tag } }
    var currentBranch: GitRef? { refs.first { $0.isCurrent } }

    var selectedCommit: Commit? {
        guard let id = selectedCommitID else { return nil }
        if let search = serverSearchHistory,
           let idx = search.indexByID[id],
           serverSearchCommits.indices.contains(idx),
           serverSearchCommits[idx].id == id {
            return serverSearchCommits[idx]
        }
        if let idx = history.indexByID[id], commits.indices.contains(idx), commits[idx].id == id {
            return commits[idx]
        }
        return commits.first { $0.id == id }
    }

    var isShowingHistory: Bool {
        switch sidebarSelection {
        case .history, .branch, .tag, .none: true
        case .changes, .conflicts, .reflog, .stash: false
        }
    }

    // MARK: - Shortcut & layout coordination

    /// True when the window is narrow enough that the toolbar folds secondary actions into "More".
    /// Fed by the view and only changes when the threshold is crossed, so it is not touched per resize frame.
    /// Deliberately view-only: collapsing the sidebar or inspector from a width callback re-enters AppKit
    /// split-view layout and crashed (SIGSEGV in `NSView._layoutSubtreeWithOldSize`).
    var isCompactWindow = false

    func toggleRightInspector() {
        guard isShowingHistory else { return }
        if showCommitInspector && selectedCommit != nil {
            showCommitInspector = false
        } else if selectedCommitID == nil {
            selectedCommitID = headSHA ?? commits.first?.id
            if selectedCommitID != nil {
                showCommitInspector = true
            }
        } else {
            showCommitInspector = true
        }
    }

    func focusSidebarFilter() {
        focusSidebarFilterToken += 1
    }

    func focusHistorySearch() {
        if !isShowingHistory {
            sidebarSelection = .history
        }
        focusSearchToken += 1
    }

    func setHistorySearchMode(_ mode: HistorySearchMode) {
        guard historySearch.mode != mode else { return }
        historySearch.mode = mode
        if mode != .quick { historySearch.fullHistoryInQuickMode = false }
        scheduleHistorySearch(immediate: true)
    }

    func triggerFullHistorySearch() {
        guard !historySearch.trimmedText.isEmpty || historySearch.hasAdvancedFilters else { return }
        if historySearch.mode == .quick {
            historySearch.fullHistoryInQuickMode = true
        }
        scheduleHistorySearch(immediate: true)
    }

    func clearHistorySearch() {
        historySearchTask?.cancel()
        historySearchTask = nil
        historySearchGeneration &+= 1
        historySearch = HistorySearchQuery()
        serverSearchHistory = nil
        serverSearchCommits = []
        activeServerQuery = nil
        historySearchError = nil
        isSearchingHistory = false
        serverSearchVersion &+= 1
    }

    /// Runs or cancels server-side `git log` search according to `historySearch`.
    func scheduleHistorySearch(immediate: Bool = false) {
        historySearchTask?.cancel()
        historySearchTask = nil
        historySearchGeneration &+= 1
        let generation = historySearchGeneration
        let query = historySearch

        guard query.requiresServerSearch else {
            if serverSearchHistory != nil || activeServerQuery != nil || historySearchError != nil || isSearchingHistory {
                serverSearchHistory = nil
                serverSearchCommits = []
                activeServerQuery = nil
                historySearchError = nil
                isSearchingHistory = false
                serverSearchVersion &+= 1
            }
            return
        }

        let repo = self.repo
        let ref = self.branchFilter
        let includeRemotes = self.showRemoteBranches
        let refs = self.refs
        let remotes = self.remotes
        let head = self.headSHA
        let paletteSize = Palette.lanes.count

        isSearchingHistory = true
        historySearchError = nil

        historySearchTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled else { return }
            }
            do {
                let list = try await repo.searchLog(query, ref: ref, includeRemotes: includeRemotes)
                guard !Task.isCancelled else { return }
                let derived = await Task.detached(priority: .userInitiated) {
                    let history = Self.deriveHistory(list: list, refs: refs, showRemote: includeRemotes, head: head,
                                                     previous: [], previousHead: nil, paletteSize: paletteSize)
                        ?? ([], .empty)
                    let avatars = AvatarStore.prepareRegistration(commits: history.commits, remotes: remotes)
                    return (commits: history.commits, history: history.history, avatars: avatars)
                }.value
                guard !Task.isCancelled, let self, generation == self.historySearchGeneration else { return }
                AvatarStore.shared.applyRegistration(derived.avatars)
                self.serverSearchCommits = derived.commits
                self.serverSearchHistory = derived.history
                self.activeServerQuery = query
                self.historySearchError = nil
                self.isSearchingHistory = false
                self.serverSearchVersion &+= 1
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self, generation == self.historySearchGeneration else { return }
                self.serverSearchCommits = []
                self.serverSearchHistory = .empty
                self.activeServerQuery = query
                self.historySearchError = error.localizedDescription
                self.isSearchingHistory = false
                self.serverSearchVersion &+= 1
            }
        }
    }

    func focusDiffFind() {
        focusDiffFindToken += 1
    }

    func focusCommitSummary() {
        sidebarSelection = .changes
        focusCommitSummaryToken += 1
    }

    func jumpToHead() {
        guard headSHA != nil else { return }
        if !isShowingHistory {
            sidebarSelection = .history
        }
        jumpToHeadToken += 1
    }

    func openDiff(_ source: DiffSource, showBlame: Bool = false) {
        diffRequestShowBlame = showBlame
        diffRequest = source
    }

    /// Switches to the Commit Graph and selects/scrolls to `sha`, warning if it isn't in loaded history.
    func revealCommit(_ sha: String) {
        if !isShowingHistory {
            sidebarSelection = .history
        }
        if commits.contains(where: { $0.id == sha }) {
            selectedCommitID = sha
            showCommitInspector = true
        } else {
            info("Commit \(sha.prefix(8)) is outside the loaded history (increase Commit Graph limit in Settings).")
        }
    }

    func copySelectedCommitSHA() {
        guard isShowingHistory, let sha = selectedCommitID else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(sha, forType: .string)
        info("Copied \(sha.prefix(7))")
    }

    func presentStashSheet(paths: [String] = []) {
        guard !status.isClean else { return }
        stashSheetRequest = StashSheetRequest(paths: paths)
    }

    func openCompare(baseRef: String, baseLabel: String, targetRef: String, targetLabel: String, mode: CompareMode = .twoDot) {
        compareRequest = CompareRequest(
            repoPath: repo.url.path,
            baseRef: baseRef,
            baseLabel: baseLabel,
            targetRef: targetRef,
            targetLabel: targetLabel,
            mode: mode
        )
    }

    func presentInteractiveRebase(_ preset: InteractiveRebaseRequest.Preset) {
        guard status.branch != nil else {
            info("Check out a branch before starting an interactive rebase.")
            return
        }
        guard status.operation == nil else {
            info("Finish or abort the current \(status.operation?.noun ?? "operation") before rebasing.")
            return
        }
        interactiveRebaseRequest = InteractiveRebaseRequest(preset: preset)
    }

    func runInteractiveRebase(_ plan: InteractiveRebasePlan) async throws {
        let previousSHA = headSHA
        let branch = status.branch
        busyOperation = "Rebasing…"
        beginWatcherSuppression()
        defer {
            if busyOperation == "Rebasing…" { busyOperation = nil }
            endWatcherSuppression()
            drainPendingWatchScope()
        }
        do {
            try await repo.runInteractiveRebase(plan)
            await reload()
            if let previousSHA, previousSHA != headSHA {
                let action = UndoableAction.rebase(previousSHA: previousSHA, branch: branch, summary: plan.summaryText, targetSHA: headSHA)
                undoStack.push(action)
                toast = Toast(kind: .success,
                              message: "Interactive rebase complete (\(plan.summaryText))",
                              actions: [.undoAction(action.id)])
            } else {
                toast = Toast(kind: .success, message: "Interactive rebase complete (\(plan.summaryText))")
            }
        } catch {
            await reload()
            if status.operation == .rebase && !status.conflicted.isEmpty {
                toast = Toast(kind: .info, message: "Rebase stopped on conflicts. Resolve them, then continue or abort.")
            }
            throw error
        }
    }

    func stashChanges() async {
        guard !status.isClean else { return }
        await perform("Stashing…", success: "Changes stashed", toolbarAction: .stash) { try await $0.stashPush() }
    }

    /// Runs a customized stash from `StashSheet`, throwing git errors back to the sheet while suppressing watcher noise.
    func stashChanges(_ options: GitRepository.StashOptions) async throws {
        beginToolbarAction(.stash)
        beginWatcherSuppression()
        defer {
            endToolbarAction(.stash)
            endWatcherSuppression()
            drainPendingWatchScope()
        }
        try await repo.stashPush(options)
        await reload()
    }

    func popLatestStash() async {
        guard !stashes.isEmpty else { return }
        await perform("Popping stash…", success: "Stash applied", toolbarAction: .stash) { try await $0.stashPop() }
    }

    func stageAllChanges() async {
        guard !status.unstaged.isEmpty else { return }
        await perform("Staging…", reload: .workingTree) { try await $0.stageAll() }
    }

    func unstageAllChanges() async {
        guard !status.staged.isEmpty else { return }
        await perform("Unstaging…", reload: .workingTree) { try await $0.unstageAll() }
    }

    // MARK: - Loading

    /// How long loaded data counts as fresh when a tab is re-selected.
    static let staleInterval: TimeInterval = 10

    /// Whether re-selecting this tab should reload it: never loaded, flagged by `needsRefresh`, or older than `staleInterval`.
    func needsReload(now: Date = .now) -> Bool {
        guard hasLoadedOnce, let lastLoadedAt else { return true }
        return needsRefresh || now.timeIntervalSince(lastLoadedAt) > Self.staleInterval
    }

    func markLoaded(at date: Date = .now) {
        hasLoadedOnce = true
        needsRefresh = false
        lastLoadedAt = date
    }

    func refresh() async {
        beginToolbarAction(.refresh)
        defer { endToolbarAction(.refresh) }
        await reload(forceReflogRefresh: true, forceWorktreeCheck: true)
    }

    func noteWindowResignedKey() {
        focusRevalidateTask?.cancel()
        focusRevalidateTask = nil
        windowResignedAt = ContinuousClock.now
    }

    /// Revalidates this active repository after the window regains focus, deferred past the activation frame.
    /// Uses zero-subprocess POSIX `stat` fingerprinting first and only escalates to `reload()` when refs/HEAD changed.
    func scheduleFocusRevalidation() {
        focusRevalidateTask?.cancel()
        focusRevalidateTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.focusRevalidateDelay)
            guard !Task.isCancelled, let self else { return }
            await self.revalidateOnWindowFocus()
        }
    }

    enum FocusRevalidationAction: Equatable {
        case none
        case workingTreeStatus
        case fullReload
    }

    @discardableResult
    func revalidateOnWindowFocus(now: ContinuousClock.Instant = .now) async -> FocusRevalidationAction {
        guard !isLoading, !isBusy else { return .none }
        guard hasLoadedOnce else {
            await reload()
            return .fullReload
        }
        if needsRefresh {
            await reload()
            return .fullReload
        }

        let dirs = await resolveGitDirectories()
        let branch = status.branch
        let previous = lastMetadataFingerprint
        let current = await Task.detached(priority: .utility) {
            GitRepository.MetadataFingerprint.capture(gitDir: dirs.gitDir, commonDir: dirs.commonDir, branch: branch)
        }.value
        guard !Task.isCancelled else { return .none }

        if let previous, current.refsOrOperationDiffers(from: previous) {
            lastMetadataFingerprint = current
            await reload()
            return .fullReload
        }

        let awayDuration = windowResignedAt.map { now - $0 }
        let indexChanged = previous.map { current.indexDiffers(from: $0) } ?? true
        let watcherInactive = !(watcher?.isActive ?? false)
        let awayLongEnough = awayDuration.map { $0 >= Self.focusStatusRecheckInterval } ?? false

        lastMetadataFingerprint = current
        if indexChanged || watcherInactive || awayLongEnough {
            await refreshStatus()
            return .workingTreeStatus
        }
        return .none
    }

    private func resolveGitDirectories() async -> (gitDir: URL, commonDir: URL) {
        if let cachedGitDirs { return cachedGitDirs }
        if let fast = GitRepository.fastGitDirectories(for: repo.url) {
            cachedGitDirs = fast
            return fast
        }
        if let dirs = try? await repo.gitDirectories() {
            cachedGitDirs = dirs
            return dirs
        }
        let workingTree = URL(fileURLWithPath: GitRepository.canonicalPath(repo.url.path))
        let fallback = workingTree.appendingPathComponent(".git")
        let dirs = (fallback, fallback)
        cachedGitDirs = dirs
        return dirs
    }

    func startWatching() {
        guard !isWatchingRequested else { return }
        isWatchingRequested = true
        watcherSetupTask?.cancel()
        watcherSetupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let dirs = await self.resolveGitDirectories()
            guard !Task.isCancelled, self.isWatchingRequested else { return }
            let workingTree = URL(fileURLWithPath: GitRepository.canonicalPath(self.repo.url.path))
            let watcher = RepositoryWatcher(workingTree: workingTree, gitDir: dirs.gitDir, commonDir: dirs.commonDir) { [weak self] scope in
                Task { @MainActor [weak self] in
                    self?.handleWatcherEvent(scope)
                }
            }
            self.watcher = watcher
            watcher.start()
        }
    }

    func stopWatching() {
        isWatchingRequested = false
        focusRevalidateTask?.cancel()
        focusRevalidateTask = nil
        watcherSetupTask?.cancel()
        watcherSetupTask = nil
        watcher?.stop()
        watcher = nil
        pendingWatchScope = nil
    }

    func beginWatcherSuppression() {
        watcherSuppressionCount += 1
    }

    func endWatcherSuppression(cooldown: Duration = .milliseconds(450)) {
        watcherSuppressionCount = max(0, watcherSuppressionCount - 1)
        if watcherSuppressionCount == 0 {
            watcherSuppressedUntil = ContinuousClock.now.advanced(by: cooldown)
        }
    }

    private var isWatcherSuppressed: Bool {
        if watcherSuppressionCount > 0 { return true }
        if let until = watcherSuppressedUntil, ContinuousClock.now < until { return true }
        return false
    }

    private func handleWatcherEvent(_ scope: RepositoryWatcher.ChangeScope) {
        guard isWatchingRequested, !isWatcherSuppressed else { return }
        if isBusy || isLoading || isRefreshingStatus {
            pendingWatchScope = pendingWatchScope.map { $0.merged(with: scope) } ?? scope
            return
        }
        Task { await applyWatchScope(scope) }
    }

    private func applyWatchScope(_ scope: RepositoryWatcher.ChangeScope) async {
        switch scope {
        case .full:
            await reload()
            workingTreeVersion &+= 1
        case .workingTree:
            await refreshStatus()
            workingTreeVersion &+= 1
        }
        drainPendingWatchScope()
    }

    func drainPendingWatchScope() {
        guard isWatchingRequested, !isBusy, !isLoading, !isRefreshingStatus,
              let next = pendingWatchScope else { return }
        pendingWatchScope = nil
        guard !isWatcherSuppressed else { return }
        Task { await applyWatchScope(next) }
    }

    func reload(forceReflogRefresh: Bool = false, forceWorktreeCheck: Bool = false) async {
        isLoading = true
        defer {
            isLoading = false
            drainPendingWatchScope()
        }
        do {
            let dirs = await resolveGitDirectories()
            async let r = repo.refs()
            async let rem = repo.remoteInfos()
            async let s = repo.status(knownGitDir: dirs.gitDir)
            async let st = repo.stashes()
            async let h = repo.headSHA()
            async let w = repo.worktrees()
            async let sub = repo.submodules()
            let (refs, remotes, status, stashes, head) = try await (r, rem, s, st, h)
            // Never fail the whole reload over worktrees or submodules: keep what was shown.
            let worktrees = (try? await w) ?? self.worktrees
            var submodules = (try? await sub) ?? self.submodules
            Self.applySubmoduleDirtyFlags(&submodules, from: status)
            // `@Observable` notifies on every assignment, equal or not: skip no-ops so views that read these
            // don't re-render (and the commit graph isn't rebuilt) when nothing changed.
            let refsChanged = self.refs != refs
            let remotesChanged = self.remotes != remotes
            if refsChanged || remotesChanged {
                let index = await Task.detached(priority: .userInitiated) {
                    SidebarRefIndex.build(refs: refs, remotes: remotes)
                }.value
                sidebarRefs = index
                skipNextSidebarIndexBuild = true
                if refsChanged { self.refs = refs }
                if remotesChanged { self.remotes = remotes }
                skipNextSidebarIndexBuild = false
            }
            let statusChanged = self.status != status
            let operationChanged = self.status.operation != status.operation
            let stashesChanged = self.stashes != stashes
            let worktreesChanged = self.worktrees != worktrees
            let headChanged = self.headSHA != head
            if statusChanged {
                self.status = status
                workingTreeVersion &+= 1
            }
            if stashesChanged { self.stashes = stashes }
            if worktreesChanged { self.worktrees = worktrees }
            if self.submodules != submodules { self.submodules = submodules }
            if headChanged { self.headSHA = head }
            if worktreesChanged || forceWorktreeCheck || !hasLoadedOnce {
                worktreeCheckVersion &+= 1
            }
            if forceReflogRefresh || refsChanged || headChanged || stashesChanged || operationChanged || !hasLoadedOnce {
                reflogRefreshToken &+= 1
            }
            await reloadCommits()
            let branch = status.branch
            lastMetadataFingerprint = await Task.detached(priority: .utility) {
                GitRepository.MetadataFingerprint.capture(gitDir: dirs.gitDir, commonDir: dirs.commonDir, branch: branch)
            }.value
            markLoaded()
            if !status.conflicted.isEmpty, sidebarSelection == .history || sidebarSelection == nil {
                sidebarSelection = .conflicts
            }
        } catch {
            show(error)
        }
    }

    func reloadCommits() async {
        commitsReloadGeneration += 1
        let generation = commitsReloadGeneration
        do {
            let list: [Commit]
            if let filter = branchFilter {
                list = try await repo.log(limit: HistorySettings.limit(), all: false, ref: filter)
            } else {
                list = try await repo.log(limit: HistorySettings.limit(), all: true, includeRemotes: showRemoteBranches)
            }
            // Everything below that scales with the history runs off the main thread, on value-type snapshots.
            let refs = self.refs, remotes = self.remotes, showRemote = showRemoteBranches, head = headSHA
            let previous = commits, previousHead = history.head
            let paletteSize = Palette.lanes.count
            let result = await Task.detached(priority: .userInitiated) {
                let avatars = AvatarStore.prepareRegistration(commits: list, remotes: remotes)
                let derived = Self.deriveHistory(list: list, refs: refs, showRemote: showRemote, head: head,
                                                 previous: previous, previousHead: previousHead, paletteSize: paletteSize)
                return (avatars: avatars, derived: derived)
            }.value
            AvatarStore.shared.applyRegistration(result.avatars)
            // A newer reload started while this one was deriving: its result wins.
            guard generation == commitsReloadGeneration, let derived = result.derived else { return }
            // `@Observable` notifies on every assignment, equal or not.
            if commits != derived.commits { commits = derived.commits }
            history = derived.history
            historyVersion += 1
            if historySearch.requiresServerSearch {
                scheduleHistorySearch(immediate: true)
            }
        } catch {
            show(error)
        }
    }

    /// Attaches refs to commits and builds the row models. Returns nil when nothing changed since `previous`.
    nonisolated static func deriveHistory(list: [Commit], refs: [GitRef], showRemote: Bool, head: String?,
                                          previous: [Commit], previousHead: String?,
                                          paletteSize: Int) -> (commits: [Commit], history: HistoryModel)? {
        var list = list
        var byTarget: [String: [GitRef]] = [:]
        for ref in refs where showRemote || ref.kind != .remoteBranch {
            byTarget[ref.target, default: []].append(ref)
        }
        for i in list.indices { list[i].refs = byTarget[list[i].id] ?? [] }
        if list == previous, previousHead == head, !previous.isEmpty { return nil }
        return (list, HistoryModel.build(commits: list, head: head, paletteSize: paletteSize))
    }

    func refreshStatus() async {
        isRefreshingStatus = true
        defer {
            isRefreshingStatus = false
            drainPendingWatchScope()
        }
        do {
            let dirs = await resolveGitDirectories()
            let s = try await repo.status(knownGitDir: dirs.gitDir)
            if s != status {
                status = s
                workingTreeVersion &+= 1
            }
            if !submodules.isEmpty {
                var updated = submodules
                Self.applySubmoduleDirtyFlags(&updated, from: s)
                if updated != submodules { submodules = updated }
            }
            let branch = s.branch
            lastMetadataFingerprint = await Task.detached(priority: .utility) {
                GitRepository.MetadataFingerprint.capture(gitDir: dirs.gitDir, commonDir: dirs.commonDir, branch: branch)
            }.value
        } catch { show(error) }
    }

    // MARK: - Actions

    /// What `perform` refreshes afterwards.
    enum ReloadScope {
        /// Refs, status, stashes, HEAD and the commit list.
        case full
        /// Only the working-tree status. For stage / unstage / discard, which can't move refs or history:
        /// skips `git log --all`, which dominates the cost on big repositories.
        case workingTree
    }

    /// Runs a mutating git operation, shows progress + errors, then reloads. The user started it, so git and
    /// ssh may ask them to sign in. False when it failed or they dismissed such a question.
    @discardableResult
    func perform(_ label: String, success: String? = nil, reload scope: ReloadScope = .full,
                 remote: String? = nil, failurePrefix: String? = nil,
                 toolbarAction: ToolbarAction? = nil,
                 operation: RemoteOperation? = nil,
                 retry retryOverride: (@MainActor () async -> Void)? = nil,
                 _ op: @escaping @Sendable (GitRepository) async throws -> Void) async -> Bool {
        if let toolbarAction {
            beginToolbarAction(toolbarAction)
        } else {
            busyOperation = label
        }
        beginWatcherSuppression()
        defer {
            if let toolbarAction {
                endToolbarAction(toolbarAction)
            } else if busyOperation == label {
                busyOperation = nil
            }
            endWatcherSuppression()
            drainPendingWatchScope()
        }
        var failed = false
        var succeeded = false
        var failureDetail: String?
        var unsavedHost: String?
        let startedAt = ContinuousClock.now
        do {
            let repo = repo
            let askpassLabel = "\(name) · \(label)"
            if let operation {
                // Its own task, so Cancel can stop it without stopping whoever awaits `perform`.
                let task = Task { @MainActor () -> String? in
                    var host: String?
                    try await AskpassSession.interactive(scope: .window, label: askpassLabel,
                                                         onUnsaved: { host = $0 }) { try await op(repo) }
                    return host
                }
                operation.attach { task.cancel() }
                unsavedHost = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            } else {
                try await AskpassSession.interactive(scope: .window, label: askpassLabel,
                                                     onUnsaved: { unsavedHost = $0 }) { try await op(repo) }
            }
            succeeded = true
            if toolbarAction == .fetch || toolbarAction == .pull {
                lastFetchedAt = Date()
            }
            if let success { toast = Toast(kind: .success, message: success) }
            if let unsavedHost { toast = .unsavedSignIn(host: unsavedHost) }
        } catch is CancellationError {
            if let operation, operation.cancelledByUser {
                await clearStaleLocks(after: operation)
                toast = Toast(kind: .info, message: operation.action == .push
                              ? "Push cancelled. It may have reached the remote: check the ahead count."
                              : "\(operation.title) cancelled",
                              actions: [.showLog])
            }
            // Otherwise the user dismissed a sign-in: nothing to report.
        } catch {
            failed = true
            failureDetail = error.localizedDescription
            show(error, remote: remote, prefix: failurePrefix, retry: retryOverride ?? { [weak self] in
                await self?.perform(label, success: success, reload: scope, remote: remote, failurePrefix: failurePrefix, toolbarAction: toolbarAction, op)
            })
            if operation != nil, var shown = toast, shown.kind == .error {
                // Before "Copy Details", which sits apart at the end.
                if let i = shown.actions.firstIndex(of: .copyDetails) { shown.actions.insert(.showLog, at: i) }
                else { shown.actions.append(.showLog) }
                if shown.details == nil { shown.details = (error as? GitError)?.rawMessage }
                toast = shown
            }
        }
        switch scope {
        case .full: await reload(forceReflogRefresh: true)
        case .workingTree: await refreshStatus()
        }
        if succeeded {
            workspace?.repositoryDidMutate(self)
        }
        // A merge/rebase/cherry-pick that stops on conflicts is not a failure: point at the next step.
        if failed, let op = status.operation, !status.conflicted.isEmpty {
            toast = Toast(kind: .info, message: "\(op.title) stopped on conflicts. Resolve them, then continue or abort.")
        }
        if let toolbarAction, toolbarAction == .fetch || toolbarAction == .pull || toolbarAction == .push {
            let elapsed = startedAt.duration(to: .now)
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            if seconds >= NotificationSettings.longOpThreshold && (succeeded || failed) {
                let opTitle: String = switch toolbarAction {
                case .fetch: "Fetch"
                case .pull: "Pull"
                case .push: "Push"
                default: label
                }
                let detail = succeeded
                    ? (success ?? "\(opTitle) finished")
                    : (failureDetail ?? "\(opTitle) failed")
                NotificationService.shared.notifyLongOperation(
                    repoName: name,
                    repoPath: repo.url.path,
                    title: succeeded ? "\(opTitle) Complete" : "\(opTitle) Failed",
                    detail: detail,
                    succeeded: succeeded
                )
            }
        }
        return succeeded
    }

    // MARK: - Checkout

    /// Checks out a target. If local changes block it, asks whether to stash them first.
    func checkout(_ target: CheckoutTarget) async {
        // Git refuses a branch another worktree holds: show that worktree instead of the error.
        if case .local(let name) = target,
           let ref = localBranches.first(where: { $0.name == name }), ref.isCheckedOutElsewhere,
           let path = ref.worktreePath {
            openWorktree(at: path)
            return
        }
        busyOperation = "Checking out \(target.label)…"
        defer { busyOperation = nil }
        do {
            try await Self.runCheckout(target, repo: repo)
            toast = Toast(kind: .success, message: target.isDetached ? "Detached HEAD at \(target.label)" : "Switched to \(target.label)")
        } catch let e as GitError where e.failure == .localChangesOverwritten {
            pendingStashCheckout = target
        } catch {
            show(error)
        }
        await reload()
    }

    /// Stashes everything (including untracked files), then checks out. The stash is kept so nothing is lost.
    func stashAndCheckout(_ target: CheckoutTarget) async {
        busyOperation = "Stashing and checking out \(target.label)…"
        defer { busyOperation = nil }
        pendingStashCheckout = nil
        do {
            try await repo.stashPush(message: "Auto-stash before checkout of \(target.label)", includeUntracked: true)
            do {
                try await Self.runCheckout(target, repo: repo)
                toast = Toast(kind: .success, message: "Switched to \(target.label). Your changes are in the latest stash.")
            } catch {
                try? await repo.stashPop()      // roll back so the working tree is as the user left it
                show(error)
            }
        } catch {
            show(error)
        }
        await reload()
    }

    private static func runCheckout(_ target: CheckoutTarget, repo: GitRepository) async throws {
        switch target {
        case .local(let name): try await repo.checkout(name)
        case .remote(let name): try await repo.checkoutRemote(name)
        case .detached(let sha): try await repo.checkoutDetached(sha)
        }
    }

    /// Double-click on a remote branch: reuse the local branch of the same name when there is one.
    func checkoutRemoteBranch(_ ref: GitRef) async {
        let local = ref.name.split(separator: "/").dropFirst().joined(separator: "/")
        if localBranches.contains(where: { $0.name == local }) { await checkout(.local(local)) }
        else { await checkout(.remote(ref.name)) }
    }

    // MARK: - Remote operations

    var pullMode: GitRepository.PullMode {
        get { GitRepository.PullMode(rawValue: UserDefaults.standard.string(forKey: GitSettings.pullModeKey) ?? "") ?? .merge }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: GitSettings.pullModeKey) }
    }

    func presentAddRemote() {
        let suggested = remotes.contains(where: { $0.name == "origin" }) ? "" : "origin"
        remoteEditor = .add(suggestedName: suggested)
    }

    func presentEditRemote(_ remote: GitRemote) {
        remoteEditor = .edit(remote)
    }

    struct AutoFetchSnapshot: Sendable {
        let beforeStatus: WorkingTreeStatus
        let afterStatus: WorkingTreeStatus
        let beforeRefs: [GitRef]
        let afterRefs: [GitRef]
    }

    /// Quietly fetches all remotes without credential prompts, error toasts, or tab spinners.
    /// For background tabs (`isActiveTab == false`), skips `git log` and only updates refs + status,
    /// marking `needsRefresh = true` so history reloads lazily when the tab is visited.
    func backgroundFetch(isActiveTab: Bool = true) async -> AutoFetchSnapshot? {
        guard !isBusy, !isLoading, !remotes.isEmpty else { return nil }
        let beforeStatus = status
        let beforeRefs = refs
        let prune = GitSettings.prunesOnFetch()
        beginWatcherSuppression()
        defer {
            endWatcherSuppression()
            drainPendingWatchScope()
        }
        do {
            try await repo.fetchSilent(prune: prune)
            lastFetchedAt = Date()
            if isActiveTab {
                await reload()
            } else {
                let dirs = await resolveGitDirectories()
                async let r = repo.refs()
                async let s = repo.status(knownGitDir: dirs.gitDir)
                let (newRefs, newStatus) = try await (r, s)
                if self.refs != newRefs {
                    let remotes = self.remotes
                    let index = await Task.detached(priority: .utility) {
                        SidebarRefIndex.build(refs: newRefs, remotes: remotes)
                    }.value
                    sidebarRefs = index
                    skipNextSidebarIndexBuild = true
                    self.refs = newRefs
                    skipNextSidebarIndexBuild = false
                }
                if self.status != newStatus { self.status = newStatus }
                needsRefresh = true
            }
            return AutoFetchSnapshot(
                beforeStatus: beforeStatus,
                afterStatus: status,
                beforeRefs: beforeRefs,
                afterRefs: refs
            )
        } catch {
            // Offline or auth-required remotes stay quiet during background auto-fetch.
            return nil
        }
    }

    func fetch() async {
        let prune = GitSettings.prunesOnFetch()
        await performRemote(.fetch, "Fetching…", success: "Fetched all remotes") { try await $0.fetch(prune: prune, progress: $1) }
    }

    func fetch(remote name: String, failurePrefix: String? = nil) async {
        let prune = GitSettings.prunesOnFetch()
        await performRemote(.fetch, "Fetching \(name)…", success: "Fetched \(name)", remote: name, failurePrefix: failurePrefix) {
            try await $0.fetch(remote: name, prune: prune, progress: $1)
        }
    }

    func pull(_ mode: GitRepository.PullMode? = nil) async {
        let mode = mode ?? pullMode
        await performRemote(.pull, "Pulling (\(mode.title.lowercased()))…", success: "Pulled") { try await $0.pull(mode: mode, progress: $1) }
    }

    func push(forceWithLease: Bool = false) async {
        guard remoteOperations[.push] == nil else { return }
        if remotes.isEmpty {
            let liveRemotes = (try? await repo.remoteInfos()) ?? []
            if liveRemotes.isEmpty {
                presentAddRemote()
                info("Add a remote before pushing.")
                return
            }
            remotes = liveRemotes
        }
        let publishing = status.upstream == nil
        await performRemote(.push, forceWithLease ? "Force pushing…" : "Pushing…",
                            success: forceWithLease ? "Force pushed" : (publishing ? "Pushed and set upstream" : "Pushed")) {
            try await $0.push(forceWithLease: forceWithLease, progress: $1)
        }
    }

    func push(setUpstream branch: String) async {
        await performRemote(.push, "Pushing…", success: "Pushed \(branch)") {
            try await $0.push(setUpstream: branch, progress: $1)
        }
    }

    /// Runs a fetch, pull or push with live progress, Cancel and a log. A second request for an action that is
    /// already running is ignored, so Cancel always has one operation to stop.
    @discardableResult
    func performRemote(_ action: ToolbarAction, _ label: String, success: String? = nil,
                       remote: String? = nil, failurePrefix: String? = nil,
                       _ op: @escaping @Sendable (GitRepository, @escaping RemoteOpHandler) async throws -> Void) async -> Bool {
        guard remoteOperations[action] == nil else {
            // Already running (a menu, the sidebar, a shortcut): show it instead.
            remoteOperationPopover = action
            return false
        }
        let operation = RemoteOperation(action: action, label: label)
        remoteOperations[action] = operation
        if action == .pull { operation.fetchHead = await repo.gitPath("FETCH_HEAD") }
        defer {
            lastRemoteLog = operation.log
            remoteOperations[action] = nil
            if remoteOperationPopover == action { remoteOperationPopover = nil }
        }
        let handler = operation.handler
        return await perform(label, success: success, remote: remote, failurePrefix: failurePrefix,
                             toolbarAction: action, operation: operation,
                             retry: { [weak self] in
                                 await self?.performRemote(action, label, success: success, remote: remote,
                                                           failurePrefix: failurePrefix, op)
                             }) { try await op($0, handler) }
    }

    func cancelRemoteOperation(_ action: ToolbarAction) {
        remoteOperations[action]?.cancel()
    }

    /// ⌘.: stops every running fetch, pull and push of this tab that can be stopped.
    func cancelRemoteOperations() {
        for operation in remoteOperations.values { operation.cancel() }
    }

    var canCancelRemoteOperation: Bool {
        remoteOperations.values.contains { $0.canCancel && !$0.cancelledByUser }
    }

    var hasRemoteLog: Bool { lastRemoteLog != nil || !remoteOperations.isEmpty }

    /// The running operation's log, or the last one's.
    func showRemoteLog(for action: ToolbarAction? = nil) {
        if let running = action.flatMap({ remoteOperations[$0] }) ?? remoteOperations.values.first {
            remoteLogSheet = running.log
        } else {
            remoteLogSheet = lastRemoteLog
        }
    }

    /// git removes its lock files when stopped with SIGTERM, but not after the SIGKILL that follows if it
    /// ignores that. Removes locks the stopped operation created, unless another operation of this tab is running
    /// and may own them.
    private func clearStaleLocks(after operation: RemoteOperation) async {
        // Give a terminating git a moment to clean up after itself.
        try? await Task.sleep(for: .milliseconds(300))
        let locks = await repo.remoteOperationLocks(since: operation.startedAt)
        guard !locks.isEmpty else { return }
        let othersRunning = busyOperation != nil || runningToolbarActions.keys.contains { $0 != operation.action }
        if othersRunning {
            operation.buffer.append(line: "Left in place, another operation is running: "
                                    + locks.map(\.lastPathComponent).joined(separator: ", "))
            return
        }
        for lock in locks {
            try? FileManager.default.removeItem(at: lock)
            operation.buffer.append(line: "Removed stale lock \(lock.path)")
        }
    }

    // MARK: - Destructive operations with Undo & Recovery

    func reset(to sha: String, mode: String) async {
        let previousSHA = headSHA
        let branch = status.branch
        let ok = await perform("Resetting…") { try await $0.reset(to: sha, mode: mode) }
        if ok {
            let effectiveTarget = headSHA ?? sha
            if let previousSHA, previousSHA != effectiveTarget {
                let action = UndoableAction.reset(previousSHA: previousSHA, targetSHA: effectiveTarget, branch: branch, mode: mode)
                undoStack.push(action)
                toast = Toast(kind: .success, message: "Reset to \(sha.prefix(8))", actions: [.undoAction(action.id)])
            } else {
                toast = Toast(kind: .success, message: "Reset to \(sha.prefix(8))")
            }
        }
    }

    func rebase(onto target: String) async {
        let previousSHA = headSHA
        let branch = status.branch
        let ok = await perform("Rebasing…") { try await $0.rebase(onto: target) }
        if ok {
            if let previousSHA, previousSHA != headSHA {
                let action = UndoableAction.rebase(previousSHA: previousSHA, branch: branch, summary: "onto \(target)", targetSHA: headSHA)
                undoStack.push(action)
                toast = Toast(kind: .success, message: "Rebased onto \(target)", actions: [.undoAction(action.id)])
            } else {
                toast = Toast(kind: .success, message: "Rebased onto \(target)")
            }
        }
    }

    func deleteTag(_ ref: GitRef, alsoRemote: Bool) async {
        let name = ref.name
        let sha = ref.target
        let ok = await perform("Deleting tag…") { try await $0.deleteTag(name, alsoRemote: alsoRemote) }
        if ok {
            if alsoRemote {
                toast = Toast(kind: .success, message: "Deleted tag \(name) locally and on the remote")
            } else {
                let action = UndoableAction.deleteTag(name: name, sha: sha)
                undoStack.push(action)
                toast = Toast(kind: .success, message: "Deleted tag \(name)", actions: [.undoAction(action.id)])
            }
        }
    }

    func deleteBranch(_ ref: GitRef, force: Bool) async {
        let name = ref.name
        let sha = ref.target
        let ok = await perform("Deleting branch…") { try await $0.deleteBranch(name, force: force) }
        if ok {
            let action = UndoableAction.deleteBranch(name: name, sha: sha)
            undoStack.push(action)
            toast = Toast(kind: .success, message: "Deleted \(name)", actions: [.undoAction(action.id)])
        }
    }

    func dropStash(_ stash: Stash) async {
        let ref = stash.ref
        let sha = stash.sha
        let message = stash.message
        let ok = await perform("Dropping stash…") { try await $0.stashDrop(ref) }
        if ok {
            let action = UndoableAction.dropStash(sha: sha, message: message)
            undoStack.push(action)
            toast = Toast(kind: .success, message: "Stash dropped", actions: [.undoAction(action.id)])
        }
    }

    func undoLatestAction() async {
        guard let latest = undoStack.latest else { return }
        await undo(latest)
    }

    func undo(_ action: UndoableAction) async {
        let ok = await perform("Undoing…", success: action.restoredToastMessage) { repo in
            switch action {
            case .reset(_, let previousSHA, let expectedTargetSHA, let branch, let mode, _):
                let liveBranch = try await repo.currentBranch()
                guard liveBranch == branch else {
                    throw GitError(
                        command: "undo reset",
                        status: 1,
                        stderr: "Cannot undo reset because HEAD switched from \(branch ?? "detached HEAD") to \(liveBranch ?? "detached HEAD")."
                    )
                }
                let liveHead = try await repo.headSHA()
                guard liveHead == expectedTargetSHA else {
                    throw GitError(
                        command: "undo reset",
                        status: 1,
                        stderr: "Cannot undo reset because HEAD moved after \(expectedTargetSHA.prefix(7)). Recover \(previousSHA.prefix(7)) from Reflog instead."
                    )
                }
                if mode == "--hard" {
                    guard !(try await repo.hasUncommittedChanges()) else {
                        throw GitError(
                            command: "undo reset",
                            status: 1,
                            stderr: "Stash or commit your local changes before undoing a hard reset."
                        )
                    }
                    try await repo.reset(to: previousSHA, mode: "--hard")
                } else {
                    try await repo.reset(to: previousSHA, mode: "--mixed")
                }
            case .rebase(_, let previousSHA, let branch, _, let expectedTargetSHA, _):
                let liveBranch = try await repo.currentBranch()
                guard liveBranch == branch else {
                    throw GitError(
                        command: "undo rebase",
                        status: 1,
                        stderr: "Cannot undo rebase because HEAD switched from \(branch ?? "detached HEAD") to \(liveBranch ?? "detached HEAD")."
                    )
                }
                if let expectedTargetSHA {
                    let liveHead = try await repo.headSHA()
                    guard liveHead == expectedTargetSHA else {
                        throw GitError(
                            command: "undo rebase",
                            status: 1,
                            stderr: "Cannot undo rebase because HEAD moved after \(expectedTargetSHA.prefix(7)). Recover \(previousSHA.prefix(7)) from Reflog instead."
                        )
                    }
                }
                guard !(try await repo.hasUncommittedChanges()) else {
                    throw GitError(
                        command: "undo rebase",
                        status: 1,
                        stderr: "Stash or commit your local changes before undoing a rebase."
                    )
                }
                try await repo.reset(to: previousSHA, mode: "--hard")
            case .deleteBranch(_, let name, let sha, _):
                try await repo.restoreBranch(name: name, at: sha)
            case .dropStash(_, let sha, let message, _):
                try await repo.restoreDroppedStash(sha: sha, message: message)
            case .moveBranch(_, let name, let previousSHA, let newSHA, _):
                try await repo.moveBranch(name, to: previousSHA, expected: newSHA)
            case .deleteBranches(_, let branches, _):
                try await repo.restoreBranches(branches)
            case .dropStashes(_, let stashes, _):
                // `git stash store` pushes onto the top, as the single-stash undo does: they come back as the
                // newest stashes, oldest of them first.
                for stash in stashes { try await repo.restoreDroppedStash(sha: stash.sha, message: stash.message) }
            case .deleteTag(_, let name, let sha, _):
                try await repo.createTag(name, at: sha)
            case .deleteTags(_, let tags, _):
                for tag in tags { try await repo.createTag(tag.name, at: tag.sha) }
            }
        }
        if ok {
            undoStack.remove(id: action.id)
        }
    }

    // MARK: - Undo last commit

    /// Soft-resets HEAD~1 and hands the message to the composer. Warns first when HEAD is already on a remote.
    func undoLastCommit(confirmed: Bool = false) async {
        guard headSHA != nil else { info("There is no commit to undo."); return }
        if !confirmed, (try? await repo.isHeadPublished()) == true {
            confirmUndoPublishedCommit = true
            return
        }
        busyOperation = "Undoing last commit…"
        defer { busyOperation = nil }
        do {
            let message = try await repo.undoLastCommit()
            restoredCommitMessage = message
            toast = Toast(kind: .success, message: "Last commit undone. Changes are staged and the message is back in the composer.")
            sidebarSelection = .changes
        } catch {
            show(error)
        }
        await reload()
    }

    // MARK: - Operation in progress

    enum OperationStep { case `continue`, skip, abort }

    func advanceOperation(_ step: OperationStep) async {
        guard let op = status.operation else { return }
        let label: String, done: String
        switch step {
        case .continue: label = "Continuing \(op.command)…"; done = "\(op.title) continued"
        case .skip: label = "Skipping…"; done = "Skipped"
        case .abort: label = "Aborting \(op.command)…"; done = "\(op.title) aborted"
        }
        await perform(label, success: done) { repo in
            switch step {
            case .continue: try await repo.continueOperation(op)
            case .skip: try await repo.skipOperation(op)
            case .abort: try await repo.abortOperation(op)
            }
        }
        if status.operation == nil, step != .abort, toast?.kind == .success {
            toast = Toast(kind: .success, message: "\(op.title) finished")
        }
    }

    func show(_ error: Error, remote: String? = nil, prefix: String? = nil,
              retry: (@MainActor () async -> Void)? = nil) {
        if let git = error as? GitError, git.failure.isAccess {
            toast = accessToast(for: git, remote: remote, prefix: prefix, retry: retry)
        } else {
            toast = Toast(kind: .error, message: [prefix, error.localizedDescription].compactMap { $0 }.joined(separator: " "))
        }
    }

    func info(_ message: String) {
        toast = Toast(kind: .info, message: message)
    }
}
