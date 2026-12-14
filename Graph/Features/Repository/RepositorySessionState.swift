import Foundation
import Observation

/// Non-observable container for vertical scroll offsets so 120Hz AppKit scrolling never triggers SwiftUI updates.
@MainActor
final class ScrollOffsetBox {
    var lastMovement: ContinuousClock.Instant?
    var y: CGFloat = 0
}

/// Per-repository sidebar UI state preserved across horizontal tab switches.
@MainActor
@Observable
final class SidebarSessionState {
    struct RowsKey: Hashable {
        let repo: ObjectIdentifier
        let refsVersion: Int
        let stashesVersion: Int
        let worktreesVersion: Int
        let submodulesVersion: Int
        let filter: String
        let expansion: SidebarExpansionState
    }

    var filter = ""
    var expansion = SidebarExpansionState()
    var userToggledSubmodules = false
    /// Rows picked with ⌘/⇧-click for a batch action. Only row hosts and the batch bar read it, so changing it
    /// never rebuilds the row list.
    var batch = SidebarMultiSelection()
    @ObservationIgnored let scroll = ScrollOffsetBox()
    @ObservationIgnored private var cachedKey: RowsKey?
    @ObservationIgnored private var cachedRows: [SidebarRow] = []

    func key(for store: RepositoryStore) -> RowsKey {
        RowsKey(
            repo: store.id,
            refsVersion: store.sidebarRefsVersion,
            stashesVersion: store.stashesVersion,
            worktreesVersion: store.worktreesVersion,
            submodulesVersion: store.submodulesVersion,
            filter: filter,
            expansion: expansion
        )
    }

    @ObservationIgnored private var cursor: Int?
    private var preparationVersion = 0

    /// The view starts this task only for a large filtered list. Never publish a stale tab/query.
    func prepare(_ key: RowsKey, for store: RepositoryStore) async {
        guard key == self.key(for: store), key != cachedKey else { return }
        let index = store.sidebarRefs, stashes = store.stashes
        let worktrees = store.worktrees, modules = store.submodules
        let worker = Task.detached(priority: .userInitiated) {
            SidebarRowsBuilder.build(index: index, stashes: stashes, worktrees: worktrees,
                                     submodules: modules, filter: key.filter, expansion: key.expansion, cancellable: true)
        }
        let rows = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled, key == self.key(for: store) else { return }
        cache(rows, for: key)
        preparationVersion &+= 1
    }

    func needsPreparation(_ key: RowsKey, for store: RepositoryStore) -> Bool {
        _ = preparationVersion
        return !key.filter.isEmpty && store.refs.count > 2_000 && cachedKey != key
    }

    private func cache(_ rows: [SidebarRow], for key: RowsKey) {
        cachedRows = rows
        cachedKey = key
        cursor = nil
    }

    func rows(for store: RepositoryStore) -> [SidebarRow] {
        let key = key(for: store)
        if key == cachedKey { return cachedRows }
        let built = SidebarRowsBuilder.build(
            index: store.sidebarRefs,
            stashes: store.stashes,
            worktrees: store.worktrees,
            submodules: store.submodules,
            filter: filter,
            expansion: expansion
        )
        cache(built, for: key)
        return built
    }

    /// Subsequent arrow presses start at the previous row, without rebuilding a selectable copy.
    func adjacent(to current: SidebarItem?, delta: Int, rows: [SidebarRow], conflicts: Bool) -> (id: String, item: SidebarItem) {
        var workspace: [(id: String, item: SidebarItem)] = [("workspace:history", .history), ("workspace:changes", .changes)]
        if conflicts { workspace.append(("workspace:conflicts", .conflicts)) }
        workspace.append(("workspace:reflog", .reflog))
        guard let current else { return workspace[0] }
        let start: Int
        if let i = workspace.firstIndex(where: { $0.item == current }) {
            if i + delta < workspace.count { return workspace[max(0, i + delta)] }
            start = -1
        } else if let cursor, rows.indices.contains(cursor), rows[cursor].selectionItem == current {
            start = cursor
        } else if let i = rows.firstIndex(where: { $0.selectionItem == current }) {
            start = i
        } else {
            return workspace[0]
        }
        var next = start + delta
        while rows.indices.contains(next) {
            if let item = rows[next].selectionItem {
                cursor = next
                return (rows[next].id, item)
            }
            next += delta
        }
        if start < 0 || next < 0 { return workspace[workspace.count - 1] }
        return (rows[start].id, current)
    }
}

/// Per-repository commit graph view state (scroll offset + cached search projection).
@MainActor
final class HistorySessionState {
    let scroll = ScrollOffsetBox()
    var projection = CommitGraphProjection()

    func resolveProjection(
        history: HistoryModel,
        historyVersion: Int,
        searchText: String,
        serverHistory: HistoryModel?,
        serverVersion: Int
    ) -> CommitGraphProjection {
        if let serverHistory {
            projection.updateServerResults(history: serverHistory, serverVersion: serverVersion)
        } else {
            projection.update(history: history, historyVersion: historyVersion, rawSearchText: searchText)
        }
        return projection
    }
}

/// Per-repository commit composer draft preserved across both sidebar and horizontal tab switches.
@MainActor
@Observable
final class CommitComposerSessionState {
    var summary = ""
    var details = ""
    var amend = false
    var prefilled: String?
    var generationNote: String?
    var previousMessage: (summary: String, details: String)?
}

/// Snapshot of a file diff viewer's interactive state (scroll position, folds, view mode, search).
struct DiffViewSessionState: Equatable {
    var mode: DiffViewMode
    var wrapLines: Bool
    var ignoreWhitespace: Bool
    var showBlame: Bool
    var svgDisplayMode: SVGDisplayMode
    var expandedSideBySide: Set<Int>
    var expandedUnified: Set<Int>
    var horizontalOffset: CGFloat
    var verticalScrollY: CGFloat
    var currentChange: Int
    var isFindPresented: Bool
    var findQuery: String
    var findCaseSensitive: Bool
    var findWholeWord: Bool
}

/// Cached diff load output so returning to a file or tab renders immediately at 0ms without re-running git/diffing.
struct CachedDiffPayload {
    let key: String
    let sideA: DiffSide
    let sideB: DiffSide
    let result: DiffLoadResult
    let hunkEntries: [Int: HunkEntry]
}

/// Bounded LRU cache of `CachedDiffPayload` entries per repository.
@MainActor
final class DiffResultCache {
    private let limit: Int
    private var storage: [String: CachedDiffPayload] = [:]
    private var order: [String] = []

    init(limit: Int = 6) {
        self.limit = max(1, limit)
    }

    func payload(forKey key: String) -> CachedDiffPayload? {
        guard let hit = storage[key] else { return nil }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
            order.append(key)
        }
        return hit
    }

    func store(_ payload: CachedDiffPayload) {
        if let idx = order.firstIndex(of: payload.key) {
            order.remove(at: idx)
        }
        storage[payload.key] = payload
        order.append(payload.key)
        while order.count > limit {
            let evicted = order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }

    func removeAll() {
        storage.removeAll()
        order.removeAll()
    }

    var count: Int { storage.count }
}

/// Per-repository Changes pane state: file selection, scroll offset, commit composer draft, and diff state/cache.
@MainActor
@Observable
final class ChangesSessionState {
    var selection: Set<String> = []
    var activeID: String?
    /// Bumped after every hunk action so the diff reloads even if the file's +/- counts did not change.
    var diffRefresh = 0

    let composer = CommitComposerSessionState()
    @ObservationIgnored let listCache = ChangeListCache()
    @ObservationIgnored let listScroll = ScrollOffsetBox()
    @ObservationIgnored let diffCache = DiffResultCache(limit: 6)

    @ObservationIgnored private var diffStates: [String: DiffViewSessionState] = [:]
    @ObservationIgnored private var diffStateOrder: [String] = []
    private static let diffStateLimit = 24

    func diffState(for fileID: String) -> DiffViewSessionState? {
        diffStates[fileID]
    }

    func saveDiffState(_ state: DiffViewSessionState, for fileID: String) {
        if let idx = diffStateOrder.firstIndex(of: fileID) {
            diffStateOrder.remove(at: idx)
        }
        diffStates[fileID] = state
        diffStateOrder.append(fileID)
        while diffStateOrder.count > Self.diffStateLimit {
            let evicted = diffStateOrder.removeFirst()
            diffStates.removeValue(forKey: evicted)
        }
    }
}

struct ReflogReachabilityInputs: Equatable {
    let shas: Set<String>
    let refs: [GitRef]
    let head: String?
    let stashes: [Stash]
    let worktrees: [GitWorktree]
}

/// Per-repository Reflog pane state & cached entries so revisiting Reflog restores instantly without re-querying git.
@MainActor
@Observable
final class ReflogSessionState {
    var selectedRef = "HEAD"
    var entries: [ReflogEntry] = []
    var unreachable: Set<String> = []
    /// What `unreachable` was computed from; `nil` forces the next load to ask git again.
    var reachabilityInputs: ReflogReachabilityInputs?
    var selectedEntryID: String?
    var kindFilter: ReflogActionKind? = nil
    var searchText = ""
    var limit = ReflogView.pageSize
    var loadedLimit = 0
    /// `RepositoryStore.reflogRefreshToken` that `entries` were loaded for.
    var cachedRefreshToken = -1

    @ObservationIgnored let listCache = ReflogListCache()
    @ObservationIgnored let scroll = ScrollOffsetBox()
}

/// Per-repository Stash detail selection and cached file lists.
@MainActor
@Observable
final class StashSessionState {
    var selectedFileBySHA: [String: String] = [:]
    @ObservationIgnored var filesCacheBySHA: [String: [CommitFile]] = [:]
}

/// Complete in-session UI state for a repository tab, decoupled from live SwiftUI/AppKit views so
/// only the visible view hierarchy is mounted while any Tab X restores identically on switch.
@MainActor
final class RepositorySessionState {
    let sidebar = SidebarSessionState()
    let history = HistorySessionState()
    let changes = ChangesSessionState()
    let reflog = ReflogSessionState()
    let stash = StashSessionState()
}
