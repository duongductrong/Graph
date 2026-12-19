import AppKit
import Foundation
import Observation
import SwiftUI

/// Whether the shortcut keycaps are on screen: ⌘ held on its own for a moment. The delay keeps them from flashing
/// during ordinary shortcuts such as ⌘C.
@MainActor
@Observable
final class ShortcutHints {
    private(set) var isVisible = false
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private let delay: Duration

    init(delay: Duration = .milliseconds(450)) {
        self.delay = delay
    }

    func flagsChanged(_ flags: NSEvent.ModifierFlags) {
        guard flags.intersection([.command, .shift, .option, .control]) == .command else { return hide() }
        guard !isVisible, pending == nil else { return }
        pending = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.pending = nil
            self?.isVisible = true
        }
    }

    /// Also called when a key is pressed or the window loses focus (the ⌘ release then goes to another app).
    func hide() {
        pending?.cancel()
        pending = nil
        if isVisible { isVisible = false }
    }
}

/// A single tab in the workspace window: either an open Git repository or a New Tab picker.
@MainActor
@Observable
final class RepositoryTab: Identifiable {
    enum Content {
        case repository(url: URL, store: RepositoryStore?, error: String?)
        case newTab
    }

    let id: UUID
    var content: Content
    var isPinned: Bool
    /// Lightweight badge metadata for unloaded background tabs (single `git status --untracked-files=no`),
    /// avoiding a full `RepositoryStore` + `git log` until the tab is hovered or selected.
    var probedBadge: GitRepository.QuickBadgeStatus?

    init(id: UUID = UUID(), content: Content, isPinned: Bool = false) {
        self.id = id
        self.content = content
        self.isPinned = isPinned
    }

    var url: URL? {
        if case .repository(let url, _, _) = content { return url }
        return nil
    }

    var store: RepositoryStore? {
        if case .repository(_, let store, _) = content { return store }
        return nil
    }

    var error: String? {
        if case .repository(_, _, let error) = content { return error }
        return nil
    }

    var isNewTab: Bool {
        if case .newTab = content { return true }
        return false
    }

    var repoName: String {
        url?.lastPathComponent ?? "New Tab"
    }

    var branchLabel: String? {
        if let store {
            return store.status.branch ?? store.headSHA.map { "detached @ \($0.prefix(8))" }
        }
        return probedBadge?.branch
    }

    var isDirty: Bool {
        if let store {
            return !store.status.isClean
        }
        return probedBadge?.isDirty ?? false
    }

    var aheadCount: Int {
        if let store { return store.status.ahead }
        return probedBadge?.ahead ?? 0
    }

    var behindCount: Int {
        if let store { return store.status.behind }
        return probedBadge?.behind ?? 0
    }

    /// Only user-initiated operations (fetch, pull, checkout…). Background refreshes stay silent so a tab
    /// switch never pops a spinner into the strip.
    var isBusy: Bool {
        store?.isBusy ?? false
    }
}

/// Manages open repository tabs, active selection, lazy loading, and session persistence.
@MainActor
@Observable
final class WorkspaceStore {
    /// Per window, so only the window that has focus shows hints.
    let shortcutHints = ShortcutHints()

    static let shared = WorkspaceStore(recordsRecents: true)

    private let defaults: UserDefaults
    private let storageKey: String
    private let pinnedKey: String
    private let activeKey: String
    /// Only the app's own workspace writes to the user's Recents; test instances must not.
    private let recordsRecents: Bool

    struct ClosedTab: Equatable {
        let url: URL
        let index: Int
        let isPinned: Bool
        let store: RepositoryStore?

        static func == (lhs: ClosedTab, rhs: ClosedTab) -> Bool {
            lhs.url == rhs.url
                && lhs.index == rhs.index
                && lhs.isPinned == rhs.isPinned
                && lhs.store === rhs.store
        }
    }

    private static let maxClosedTabs = 20

    private(set) var tabs: [RepositoryTab] = [] {
        didSet { rebuildDisambiguatedTitles() }
    }
    @ObservationIgnored private var disambiguatedTitlesByID: [UUID: String] = [:]
    private(set) var closedTabs: [ClosedTab] = []
    var activeTabID: UUID? {
        didSet {
            if oldValue != activeTabID {
                syncWatchers()
            }
        }
    }
    var columnVisibility: NavigationSplitViewVisibility = .all
    var showRepoSwitcherPopover = false
    var activeSheet: RepoActionSheet? = nil
    @ObservationIgnored weak var window: NSWindow?
    var isWindowKey = false

    var canReopenClosedTab: Bool { !closedTabs.isEmpty }

    private var loadingTabIDs: Set<UUID> = []
    /// Toasts for repositories whose store is still being opened.
    @ObservationIgnored private var notices: [URL: Toast] = [:]
    /// Pending navigation to Changes (with optional draft message) when handing off from Quick Commit.
    @ObservationIgnored private var pendingQuickCommitHandoff: [String: String?] = [:]

    /// Shows `toast` in the repository's tab, now or as soon as it has opened.
    func notify(_ toast: Toast, for url: URL) {
        let url = url.standardizedFileURL
        if let store = tabs.first(where: { $0.url?.standardizedFileURL == url })?.store { store.toast = toast }
        else { notices[url] = toast }
    }

    /// Marks any open tab for `url` stale (or reloads immediately if visible) after an external Quick Commit action.
    func repoDidMutateExternally(url: URL) {
        let target = GitRepository.canonicalPath(url.path)
        for tab in tabs {
            guard let tabURL = tab.url,
                  GitRepository.canonicalPath(tabURL.path) == target,
                  let store = tab.store else { continue }
            store.needsRefresh = true
            if tab.id == activeTab?.id {
                Task { await store.reload() }
            }
        }
    }

    /// Opens `url` directly on the Changes pane and carries over any commit message drafted in Quick Commit.
    func openChangesFromQuickCommit(url: URL, draftMessage: String?) {
        let canonical = GitRepository.canonicalPath(url.path)
        if let existing = tabs.first(where: { $0.url.map { GitRepository.canonicalPath($0.path) } == canonical }),
           let store = existing.store {
            selectTab(existing.id)
            store.sidebarSelection = .changes
            if let draftMessage, !draftMessage.isEmpty {
                store.restoredCommitMessage = draftMessage
            }
            Task { await store.reload() }
            return
        }
        pendingQuickCommitHandoff[canonical] = draftMessage
        openRepositoryReplacingNewTab(url)
    }

    /// Brings the workspace window to the front, focuses the tab for `repoPath`, and selects `sha` in the Commit Graph.
    func revealCommit(_ sha: String, inRepoPath repoPath: String) {
        let canonical = GitRepository.canonicalPath(repoPath)
        let targetURL = URL(fileURLWithPath: canonical)
        if let existing = tabs.first(where: { $0.url.map { GitRepository.canonicalPath($0.path) } == canonical }) {
            selectTab(existing.id)
            if let store = existing.store, store.hasLoadedOnce {
                store.revealCommit(sha)
                QuickCommitController.shared.activateWorkspaceWindow()
                return
            }
        } else {
            openRepositoryReplacingNewTab(targetURL)
        }
        Task { @MainActor [weak self] in
            // Wait up to 15s for large repositories to finish initial `reload()` before revealing `sha`.
            for _ in 0..<150 {
                guard let self,
                      let tab = self.tabs.first(where: { $0.url.map { GitRepository.canonicalPath($0.path) } == canonical }) else {
                    break
                }
                if case .repository(_, _, let err) = tab.content, err != nil {
                    break
                }
                if let store = tab.store, store.hasLoadedOnce {
                    store.revealCommit(sha)
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        QuickCommitController.shared.activateWorkspaceWindow()
    }

    init(defaults: UserDefaults = .standard,
         storageKey: String = "workspace.openTabs",
         pinnedKey: String = "workspace.pinnedTabs",
         activeKey: String = "workspace.activeTab",
         recordsRecents: Bool = false) {
        self.defaults = defaults
        self.recordsRecents = recordsRecents
        self.storageKey = storageKey
        self.pinnedKey = pinnedKey
        self.activeKey = activeKey
        restore()
    }

    var activeTab: RepositoryTab? {
        guard let activeTabID else { return tabs.first }
        return tabs.first { $0.id == activeTabID } ?? tabs.first
    }

    var activeStore: RepositoryStore? {
        activeTab?.store
    }

    func toggleLeftSidebar() {
        withAnimation {
            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
        }
    }

    func focusSidebarFilter() {
        guard let store = activeStore else { return }
        if columnVisibility == .detailOnly {
            withAnimation { columnVisibility = .all }
        }
        store.focusSidebarFilter()
    }

    /// Opens `url` in a tab, focusing an existing tab if already open, or replacing `replacingTabID` if provided.
    func openRepository(_ url: URL, replacingTabID: UUID? = nil) {
        let standardized = url.standardizedFileURL
        closedTabs.removeAll { $0.url == standardized }

        if let existing = tabs.first(where: { $0.url?.standardizedFileURL == standardized }) {
            if let replacingTabID,
               replacingTabID != existing.id,
               let replaced = tabs.first(where: { $0.id == replacingTabID }),
               replaced.isNewTab {
                tabs.removeAll { $0.id == replacingTabID }
            }
            activeTabID = existing.id
            if recordsRecents { AppState.shared.noteOpened(standardized) }
            persist()
            ensureLoaded(for: existing, refreshIfLoaded: true)
            return
        }

        let targetTab: RepositoryTab
        if let replacingTabID, let index = tabs.firstIndex(where: { $0.id == replacingTabID }) {
            let tab = tabs[index]
            tab.content = .repository(url: standardized, store: nil, error: nil)
            tab.probedBadge = nil
            targetTab = tab
            rebuildDisambiguatedTitles()
        } else {
            let tab = RepositoryTab(content: .repository(url: standardized, store: nil, error: nil))
            tabs.append(tab)
            targetTab = tab
        }

        activeTabID = targetTab.id
        if recordsRecents { AppState.shared.noteOpened(standardized) }
        persist()
        ensureLoaded(for: targetTab, refreshIfLoaded: false)
    }

    /// Opens `url`, filling the active tab when it is an empty New Tab instead of adding another tab beside it.
    func openRepositoryReplacingNewTab(_ url: URL) {
        let replacing = activeTab?.isNewTab == true ? activeTab?.id : nil
        openRepository(url, replacingTabID: replacing)
    }

    /// What a folder handed to Graph from outside (Finder, the Dock, `open -a`, the CLI) turned out to be.
    enum FolderResolution: Equatable, Sendable {
        /// The root of the repository containing the folder, at its canonical path.
        case repository(URL)
        case notARepository(URL)
        case failed(URL, message: String)
    }

    /// A question or error about a folder opened from outside, shown by the workspace window.
    enum FolderPrompt: Identifiable, Equatable {
        case initialize(URL)
        case error(title: String, message: String)

        var id: String {
            switch self {
            case .initialize(let url): "init:\(url.path)"
            case .error(let title, let message): "error:\(title):\(message)"
            }
        }
    }

    /// Resolves any folder (or a file inside one) to the root of its repository. A subfolder or a file opens its
    /// repository; symlinked spellings resolve to one canonical path.
    nonisolated static func resolveFolder(_ url: URL) async -> FolderResolution {
        var folder = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) else {
            return .failed(folder, message: "“\(folder.path)” no longer exists.")
        }
        if !isDirectory.boolValue { folder = folder.deletingLastPathComponent() }
        do {
            let repo = try await GitRepository.open(folder)
            return .repository(URL(fileURLWithPath: GitRepository.canonicalPath(repo.url.path)))
        } catch let error as GitError where error.stderr.lowercased().contains("not a git repository") {
            return .notARepository(folder)
        } catch {
            return .failed(folder, message: error.localizedDescription)
        }
    }

    /// Set when a folder opened from outside needs an answer (initialize it?) or could not be opened.
    var folderPrompt: FolderPrompt?

    /// Opens a folder handed to Graph from outside: every entry point (Finder, the Dock icon and menu, `open -a`,
    /// `graph open`, `graph://open`) goes through here so they all land on the repository root.
    @discardableResult
    func openFolder(_ url: URL) async -> FolderResolution {
        let resolution = await Self.resolveFolder(url)
        // A folder from outside supersedes the Open Repository dialog (shown on launch with no tabs).
        if activeSheet == .open { activeSheet = nil }
        switch resolution {
        case .repository(let root):
            openRepositoryReplacingNewTab(root)
        case .notARepository(let folder):
            folderPrompt = .initialize(folder)
        case .failed(let folder, let message):
            folderPrompt = .error(title: "Couldn't Open “\(folder.lastPathComponent)”", message: message)
        }
        return resolution
    }

    /// Runs `git init` in `folder` (on a "main" branch, leaving its files as they are) and opens it.
    func initializeRepository(at folder: URL) async {
        do {
            let repo = try await GitRepository.create(at: folder)
            openRepositoryReplacingNewTab(repo.url)
        } catch {
            folderPrompt = .error(title: "Couldn't Initialize Repository", message: error.localizedDescription)
        }
    }

    /// Opens a worktree folder, reusing a tab that already shows it under another spelling of the path.
    func openWorktree(_ url: URL) {
        let path = GitRepository.canonicalPath(url.path)
        if let tab = tabs.first(where: { $0.url.map { GitRepository.canonicalPath($0.path) } == path }) {
            selectTab(tab.id)
        } else {
            openRepository(url)
        }
    }

    /// Opens an initialized submodule folder in a tab, reusing an existing tab for the same canonical path.
    func openSubmodule(_ url: URL) {
        openWorktree(url)
    }

    /// Closes tabs for submodules that were deinitialized or removed (including any nested submodules inside them).
    func submodulesDidChange(from source: RepositoryStore, removed: [String] = []) {
        let gone = removed.map(GitRepository.canonicalPath)
        guard !gone.isEmpty else { return }
        func isRemoved(_ candidate: String) -> Bool {
            gone.contains { candidate == $0 || candidate.hasPrefix($0 + "/") }
        }
        for tab in tabs where tab.store !== source {
            guard let url = tab.url else { continue }
            let path = GitRepository.canonicalPath(url.path)
            if isRemoved(path) { removeTab(tab.id) }
        }
        closedTabs.removeAll { isRemoved(GitRepository.canonicalPath($0.url.path)) }
        if recordsRecents {
            for url in AppState.shared.recentRepositories where isRemoved(GitRepository.canonicalPath(url.path)) {
                AppState.shared.removeRecent(url)
            }
        }
    }

    /// When a submodule tab mutates (commit, checkout, etc.), marks any open enclosing parent repository tab stale.
    func repositoryDidMutate(_ source: RepositoryStore) {
        let sourcePath = GitRepository.canonicalPath(source.repo.url.path)
        for tab in tabs where tab.store !== source {
            guard let url = tab.url else { continue }
            let parentPath = GitRepository.canonicalPath(url.path)
            if sourcePath.hasPrefix(parentPath + "/") {
                tab.store?.needsRefresh = true
            }
        }
    }

    /// Called after `source` added, removed, locked or pruned worktrees: closes the tabs of removed ones and
    /// marks the other tabs of the same repository stale, since they share its refs.
    func worktreesDidChange(from source: RepositoryStore, removed: [String] = []) {
        let gone = Set(removed.map(GitRepository.canonicalPath))
        let siblings = Set(source.worktrees.map { GitRepository.canonicalPath($0.path) })
        for tab in tabs where tab.store !== source {
            guard let url = tab.url else { continue }
            let path = GitRepository.canonicalPath(url.path)
            if gone.contains(path) { removeTab(tab.id) }
            else if siblings.contains(path) { tab.store?.needsRefresh = true }
        }
        closedTabs.removeAll { gone.contains(GitRepository.canonicalPath($0.url.path)) }
        if recordsRecents {
            for url in AppState.shared.recentRepositories where gone.contains(GitRepository.canonicalPath(url.path)) {
                AppState.shared.removeRecent(url)
            }
        }
    }

    /// Shows the Open Repository dialog; the repository chosen there opens in a new tab.
    func presentOpenRepository() {
        activeSheet = .open
    }

    /// Opens a New Tab picker, or keeps the current tab active if it is already a New Tab.
    func openNewTab() {
        if let current = activeTab, current.isNewTab {
            activeTabID = current.id
            return
        }
        let tab = RepositoryTab(content: .newTab)
        tabs.append(tab)
        activeTabID = tab.id
    }

    func selectTab(_ id: UUID) {
        guard id != activeTab?.id, let tab = tabs.first(where: { $0.id == id }) else { return }
        activeTabID = id
        persist()
        ensureLoaded(for: tab, refreshIfLoaded: true)
    }

    func selectPreviousTab() {
        guard tabs.count > 1, let currentID = activeTab?.id,
              let idx = tabs.firstIndex(where: { $0.id == currentID }) else { return }
        let prevIdx = (idx - 1 + tabs.count) % tabs.count
        selectTab(tabs[prevIdx].id)
    }

    func selectNextTab() {
        guard tabs.count > 1, let currentID = activeTab?.id,
              let idx = tabs.firstIndex(where: { $0.id == currentID }) else { return }
        let nextIdx = (idx + 1) % tabs.count
        selectTab(tabs[nextIdx].id)
    }

    func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectTab(tabs[index].id)
    }

    /// Closes an unpinned tab. Returns `true` if at least one tab remains open, including when a pin blocks closing.
    @discardableResult
    func closeTab(_ id: UUID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == id }), !tab.isPinned else { return !tabs.isEmpty }
        return removeTab(id)
    }

    /// Explicit context-menu action: reopening this tab restores it without a pin.
    @discardableResult
    func unpinAndCloseTab(_ id: UUID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == id }) else { return !tabs.isEmpty }
        tab.isPinned = false
        return removeTab(id)
    }

    /// Also used for removed worktrees and submodules, whose tabs must go even when pinned.
    @discardableResult
    private func removeTab(_ id: UUID) -> Bool {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return !tabs.isEmpty }
        let wasActive = activeTabID == id
        let removed = tabs.remove(at: idx)
        removed.store?.stopWatching()
        recordClosedTab(removed, at: idx)
        loadingTabIDs.remove(id)

        if tabs.isEmpty {
            activeTabID = nil
            persist()
            return false
        }

        if wasActive {
            let nextIdx = min(idx, tabs.count - 1)
            let nextTab = tabs[nextIdx]
            activeTabID = nextTab.id
            ensureLoaded(for: nextTab, refreshIfLoaded: true)
        }
        persist()
        return true
    }

    func closeOtherTabs(keeping id: UUID) {
        guard let kept = tabs.first(where: { $0.id == id }) else { return }
        for (idx, tab) in tabs.enumerated().reversed() where tab.id != id && !tab.isPinned {
            tab.store?.stopWatching()
            recordClosedTab(tab, at: idx)
        }
        tabs.removeAll { $0.id != id && !$0.isPinned }
        activeTabID = kept.id
        loadingTabIDs.formIntersection(tabs.map(\.id))
        persist()
        ensureLoaded(for: kept, refreshIfLoaded: false)
    }

    func closeTabsToTheRight(of id: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let removedIDs = Set(tabs.dropFirst(idx + 1).filter { !$0.isPinned }.map(\.id))
        guard !removedIDs.isEmpty else { return }
        for i in stride(from: tabs.count - 1, through: idx + 1, by: -1) where removedIDs.contains(tabs[i].id) {
            tabs[i].store?.stopWatching()
            recordClosedTab(tabs[i], at: i)
        }
        tabs.removeAll { removedIDs.contains($0.id) }
        loadingTabIDs.subtract(removedIDs)
        if let activeTabID, removedIDs.contains(activeTabID) {
            self.activeTabID = id
            if let tab = tabs.first(where: { $0.id == id }) {
                ensureLoaded(for: tab, refreshIfLoaded: true)
            }
        }
        persist()
    }

    /// Reopens the most recently closed repository tab at its original position and pinned state.
    @discardableResult
    func reopenClosedTab() -> Bool {
        while let entry = closedTabs.popLast() {
            guard !tabs.contains(where: { $0.url?.standardizedFileURL == entry.url }),
                  FileManager.default.fileExists(atPath: entry.url.path) else { continue }

            let pinnedCount = tabs.prefix(while: \.isPinned).count
            let insertIndex: Int
            if entry.isPinned {
                insertIndex = min(max(entry.index, 0), pinnedCount)
            } else {
                insertIndex = min(max(entry.index, pinnedCount), tabs.count)
            }

            let tab = RepositoryTab(
                content: .repository(url: entry.url, store: entry.store, error: nil),
                isPinned: entry.isPinned
            )
            tabs.insert(tab, at: insertIndex)
            activeTabID = tab.id
            if recordsRecents { AppState.shared.noteOpened(entry.url) }
            persist()
            ensureLoaded(for: tab, refreshIfLoaded: true)
            return true
        }
        return false
    }

    private func recordClosedTab(_ tab: RepositoryTab, at index: Int) {
        guard let url = tab.url?.standardizedFileURL else { return }
        closedTabs.removeAll { $0.url == url }
        // Retain the live `RepositoryStore` only for the most recently closed tab so instant ⇧⌘T reopen stays warm
        // without holding up to 20 closed repositories' full commit graphs in memory.
        for i in closedTabs.indices where closedTabs[i].store != nil {
            let old = closedTabs[i]
            closedTabs[i] = ClosedTab(url: old.url, index: old.index, isPinned: old.isPinned, store: nil)
        }
        closedTabs.append(ClosedTab(url: url, index: index, isPinned: tab.isPinned, store: tab.store))
        if closedTabs.count > Self.maxClosedTabs {
            closedTabs.removeFirst(closedTabs.count - Self.maxClosedTabs)
        }
    }

    /// Toggles pin state and keeps pinned tabs grouped at the leading edge.
    func togglePin(_ id: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs.remove(at: idx)
        tab.isPinned.toggle()
        if tab.isPinned {
            let insertAt = tabs.firstIndex(where: { !$0.isPinned }) ?? tabs.count
            tabs.insert(tab, at: insertAt)
        } else {
            let insertAt = tabs.firstIndex(where: { !$0.isPinned }) ?? tabs.count
            tabs.insert(tab, at: insertAt)
        }
        persist()
    }

    /// Moves a tab to the position of another tab, keeping pinned/unpinned groups separated.
    func moveTab(fromID: UUID, toID: UUID) {
        guard fromID != toID,
              let fromIndex = tabs.firstIndex(where: { $0.id == fromID }),
              let toIndex = tabs.firstIndex(where: { $0.id == toID }) else { return }
        let moving = tabs[fromIndex]
        let target = tabs[toIndex]
        guard moving.isPinned == target.isPinned else { return }

        tabs.remove(at: fromIndex)
        let destination = fromIndex < toIndex ? toIndex : toIndex
        tabs.insert(moving, at: min(destination, tabs.count))
        persist()
    }

    /// Returns `repoName` normally, or `parent/repoName` when multiple open tabs share the same folder name.
    /// O(1) dictionary lookup precomputed whenever `tabs` changes.
    func disambiguatedTitle(for tab: RepositoryTab) -> String {
        if let cached = disambiguatedTitlesByID[tab.id] { return cached }
        return Self.computeDisambiguatedTitle(for: tab, among: tabs)
    }

    private func rebuildDisambiguatedTitles() {
        let repositoryTabs = tabs.filter { $0.url != nil }
        let titles = Self.disambiguatedTitles(for: repositoryTabs.compactMap(\.url))
        var map: [UUID: String] = [:]
        map.reserveCapacity(tabs.count)
        for tab in tabs where tab.url == nil { map[tab.id] = "New Tab" }
        for (tab, title) in zip(repositoryTabs, titles) { map[tab.id] = title }
        disambiguatedTitlesByID = map
    }

    private static func computeDisambiguatedTitle(for tab: RepositoryTab, among tabs: [RepositoryTab]) -> String {
        guard let url = tab.url else { return "New Tab" }
        let others = tabs.compactMap(\.url)
        guard let index = others.firstIndex(of: url) else { return url.lastPathComponent }
        return disambiguatedTitles(for: others)[index]
    }

    /// Folder names, with `parent/name` for names that appear more than once (case-insensitively). Shared by the tab
    /// strip and the Dock menu so a repository reads the same in both.
    nonisolated static func disambiguatedTitles(for urls: [URL]) -> [String] {
        var counts: [String: Int] = [:]
        for url in urls { counts[url.lastPathComponent.lowercased(), default: 0] += 1 }
        return urls.map { url in
            let name = url.lastPathComponent
            guard (counts[name.lowercased()] ?? 0) > 1 else { return name }
            let parent = url.deletingLastPathComponent().lastPathComponent
            return parent.isEmpty || parent == "/" ? name : "\(parent)/\(name)"
        }
    }

    /// Opens the repository for `tab` if needed, and refreshes it when `refreshIfLoaded` is set and its data is stale.
    func ensureLoaded(for tab: RepositoryTab, refreshIfLoaded: Bool) {
        guard case .repository(_, let existingStore, _) = tab.content else { return }

        if let existingStore {
            if refreshIfLoaded { refreshIfNeeded(existingStore) }
            return
        }
        openStore(for: tab, loadHistory: true)
    }

    /// Bootstraps the workspace window: loads ONLY the active tab in full, starts its watcher, and schedules
    /// lightweight status badge probes for unloaded background tabs (zero `git log` until hovered or clicked).
    func bootstrapOnAppear() {
        if let active = activeTab {
            ensureLoaded(for: active, refreshIfLoaded: false)
        }
        syncWatchers()
        scheduleBackgroundBadgeProbe()
    }

    /// Prefetches an unloaded background tab on user intent (e.g., hovering its tab pill for >150ms).
    func prefetchTab(_ id: UUID) {
        guard id != activeTab?.id,
              let tab = tabs.first(where: { $0.id == id }),
              case .repository(_, let existingStore, let error) = tab.content,
              error == nil else { return }
        if let existingStore {
            if !existingStore.hasLoadedOnce && !existingStore.isLoading {
                Task { @MainActor in await existingStore.reload() }
            }
        } else {
            openStore(for: tab, loadHistory: true)
        }
    }

    @ObservationIgnored private var badgeProbeTask: Task<Void, Never>?

    /// Sequentially probes unloaded background tabs with a single lightweight `git status --untracked-files=no`
    /// so dirty/ahead/behind badges appear in the tab strip without allocating `RepositoryStore` or running `git log`.
    func scheduleBackgroundBadgeProbe() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        badgeProbeTask?.cancel()
        badgeProbeTask = Task { @MainActor [weak self] in
            // Let the active repository finish its initial load first.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self else { return }
            let targets = self.tabs.filter { $0.id != self.activeTab?.id && $0.store == nil && $0.error == nil && $0.url != nil }
            for tab in targets {
                guard !Task.isCancelled else { break }
                guard tab.store == nil, tab.error == nil, let url = tab.url,
                      self.tabs.contains(where: { $0.id == tab.id }) else { continue }
                let badge = await Task.detached(priority: .utility) {
                    try? await GitRepository(url: url).quickBadgeStatus()
                }.value
                guard !Task.isCancelled, tab.store == nil else { continue }
                if let badge, tab.probedBadge != badge {
                    tab.probedBadge = badge
                }
            }
        }
    }

    /// Keeps an active FSEvents watcher on the visible repository tab only, stopping background ones.
    func syncWatchers() {
        let activeID = activeTab?.id
        for tab in tabs {
            guard let store = tab.store else { continue }
            if tab.id == activeID {
                store.startWatching()
            } else {
                store.stopWatching()
            }
        }
    }

    func stopAllWatchers() {
        badgeProbeTask?.cancel()
        badgeProbeTask = nil
        for tab in tabs {
            tab.store?.stopWatching()
        }
    }

    /// Marks background tabs as possibly out of date, for when the window regains focus.
    func markBackgroundTabsStale() {
        for tab in tabs where tab.id != activeTab?.id {
            tab.store?.needsRefresh = true
        }
    }

    /// Reloads `store` when it is stale, one runloop turn later so the tab switch itself paints first.
    func refreshIfNeeded(_ store: RepositoryStore) {
        guard !store.isLoading, store.needsReload() else { return }
        Task { @MainActor in
            await Task.yield()
            guard !store.isLoading, store.needsReload() else { return }
            await store.reload()
        }
    }

    private func openStore(for tab: RepositoryTab, loadHistory: Bool) {
        guard case .repository(let url, _, _) = tab.content,
              !loadingTabIDs.contains(tab.id) else { return }
        loadingTabIDs.insert(tab.id)

        Task { @MainActor [weak self, weak tab] in
            defer { self?.loadingTabIDs.remove(tab?.id ?? UUID()) }
            do {
                let repo = try await GitRepository.open(url)
                guard let tab, tab.url?.standardizedFileURL == url.standardizedFileURL else { return }
                let store = RepositoryStore(repo: repo)
                store.workspace = self
                store.toast = self?.notices.removeValue(forKey: url.standardizedFileURL)
                let canonical = GitRepository.canonicalPath(url.path)
                if let handoff = self?.pendingQuickCommitHandoff.removeValue(forKey: canonical) {
                    store.sidebarSelection = .changes
                    if let draft = handoff, !draft.isEmpty {
                        store.restoredCommitMessage = draft
                    }
                }
                tab.content = .repository(url: url, store: store, error: nil)
                tab.probedBadge = nil
                self?.syncWatchers()
                if self?.activeTab?.id == tab.id || loadHistory {
                    await store.reload()
                }
            } catch {
                guard let tab, tab.url?.standardizedFileURL == url.standardizedFileURL else { return }
                tab.content = .repository(url: url, store: nil, error: error.localizedDescription)
            }
        }
    }

    #if DEBUG || GRAPH_PERF
    /// Test seam: installs tabs that already have stores, bypassing `git rev-parse`.
    func adoptTabsForTesting(_ newTabs: [RepositoryTab], active: UUID?) {
        tabs = newTabs
        activeTabID = active
        for tab in newTabs { tab.store?.workspace = self }
    }
    #endif

    func persist() {
        let repoTabs = tabs.compactMap { tab -> (path: String, pinned: Bool)? in
            guard let url = tab.url else { return nil }
            return (url.standardizedFileURL.path, tab.isPinned)
        }
        defaults.set(repoTabs.map(\.path), forKey: storageKey)
        defaults.set(repoTabs.filter(\.pinned).map(\.path), forKey: pinnedKey)
        defaults.set(activeTab?.url?.standardizedFileURL.path, forKey: activeKey)
    }

    func restore() {
        let paths = defaults.stringArray(forKey: storageKey) ?? []
        let pinnedSet = Set(defaults.stringArray(forKey: pinnedKey) ?? [])
        let activePath = defaults.string(forKey: activeKey)

        // Pinned tabs always come back; the rest only when the user wants the last session reopened.
        let reopensAll = WorkspaceSettings.reopensTabs(defaults)

        var seen = Set<String>()
        var restored: [RepositoryTab] = []
        for path in paths {
            let standardized = URL(fileURLWithPath: path).standardizedFileURL
            let stdPath = standardized.path
            guard !seen.contains(stdPath),
                  reopensAll || pinnedSet.contains(stdPath),
                  FileManager.default.fileExists(atPath: stdPath) else { continue }
            seen.insert(stdPath)
            restored.append(
                RepositoryTab(
                    content: .repository(url: standardized, store: nil, error: nil),
                    isPinned: pinnedSet.contains(stdPath)
                )
            )
        }

        // Ensure pinned tabs stay grouped at the leading edge.
        let pinned = restored.filter(\.isPinned)
        let unpinned = restored.filter { !$0.isPinned }
        tabs = pinned + unpinned

        if let activePath,
           let match = tabs.first(where: { $0.url?.standardizedFileURL.path == activePath }) {
            activeTabID = match.id
        } else {
            activeTabID = tabs.first?.id
        }
    }
}
