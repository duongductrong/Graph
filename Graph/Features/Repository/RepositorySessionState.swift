import Foundation
import Observation

/// Non-observable container for vertical scroll offsets so 120Hz AppKit scrolling never triggers SwiftUI updates.
@MainActor
final class ScrollOffsetBox {
    var y: CGFloat = 0
}

/// Per-repository sidebar UI state preserved across horizontal tab switches.
@MainActor
@Observable
final class SidebarSessionState {
    private struct RowsKey: Equatable {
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

    /// Returns cached flattened rows, rebuilding only when refs/stashes/worktrees/submodules/filter/expansion changed.
    func rows(for store: RepositoryStore) -> [SidebarRow] {
        let key = RowsKey(
            refsVersion: store.sidebarRefsVersion,
            stashesVersion: store.stashesVersion,
            worktreesVersion: store.worktreesVersion,
            submodulesVersion: store.submodulesVersion,
            filter: filter,
            expansion: expansion
        )
        if key == cachedKey { return cachedRows }
        let built = SidebarRowsBuilder.build(
            index: store.sidebarRefs,
            stashes: store.stashes,
            worktrees: store.worktrees,
            submodules: store.submodules,
            filter: filter,
            expansion: expansion
        )
        cachedKey = key
        cachedRows = built
        return built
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
