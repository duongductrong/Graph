import AppKit
import SwiftUI
import XCTest
@testable import Graph

@MainActor
final class TabSessionStateTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var tempRoot: URL!

    override func setUp() {
        super.setUp()
        suiteName = "com.trongduong.graph.tests.session.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("GraphSessionTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        defaults = nil
        suiteName = nil
        tempRoot = nil
        super.tearDown()
    }

    private func makeRepoDir(_ name: String) throws -> URL {
        let url = tempRoot.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.standardizedFileURL
    }

    func testHorizontalTabSwitchRestoresAllSessionStateAcrossSixTabs() throws {
        let workspace = WorkspaceStore(defaults: defaults)
        var stores: [RepositoryStore] = []
        var tabs: [RepositoryTab] = []
        for i in 0..<6 {
            let dir = try makeRepoDir("repo-\(i)")
            let store = RepositoryStore(repo: GitRepository(url: dir))
            store.markLoaded()
            stores.append(store)
            tabs.append(RepositoryTab(content: .repository(url: dir, store: store, error: nil)))
        }
        workspace.adoptTabsForTesting(tabs, active: tabs[0].id)

        // Populate rich in-session state on Tab A (index 0).
        let storeA = stores[0]
        storeA.sidebarSelection = .changes
        storeA.sessionState.sidebar.filter = "release"
        storeA.sessionState.sidebar.expansion.tags = true
        storeA.sessionState.sidebar.expansion.branches = false
        storeA.sessionState.sidebar.scroll.y = 184
        storeA.sessionState.history.scroll.y = 640
        storeA.sessionState.changes.selection = ["W:Sources/App.swift"]
        storeA.sessionState.changes.activeID = "W:Sources/App.swift"
        storeA.sessionState.changes.listScroll.y = 92
        storeA.sessionState.changes.composer.summary = "feat: restore tab session state"
        storeA.sessionState.changes.composer.details = "Keep draft and scroll across switches"
        storeA.sessionState.changes.composer.amend = true
        let savedDiffState = DiffViewSessionState(
            mode: .unified,
            wrapLines: true,
            ignoreWhitespace: false,
            showBlame: false,
            svgDisplayMode: .code,
            expandedSideBySide: [1, 3],
            expandedUnified: [2],
            horizontalOffset: 48,
            verticalScrollY: 312,
            currentChange: 2,
            isFindPresented: true,
            findQuery: "session",
            findCaseSensitive: true,
            findWholeWord: false
        )
        storeA.sessionState.changes.saveDiffState(savedDiffState, for: "W:Sources/App.swift")
        storeA.sessionState.reflog.selectedRef = "main"
        storeA.sessionState.reflog.kindFilter = .reset
        storeA.sessionState.reflog.searchText = "recover"
        storeA.sessionState.reflog.scroll.y = 220

        // Cycle through all 6 tabs (beyond the old RetainedStoreViews limit of 3) and return to Tab A.
        for i in 1..<6 {
            workspace.selectTab(tabs[i].id)
            XCTAssertEqual(workspace.activeTabID, tabs[i].id)
        }
        workspace.selectTab(tabs[0].id)

        let restored = try XCTUnwrap(workspace.activeStore)
        XCTAssertTrue(restored === storeA)
        XCTAssertEqual(restored.sidebarSelection, .changes)
        XCTAssertEqual(restored.sessionState.sidebar.filter, "release")
        XCTAssertTrue(restored.sessionState.sidebar.expansion.tags)
        XCTAssertFalse(restored.sessionState.sidebar.expansion.branches)
        XCTAssertEqual(restored.sessionState.sidebar.scroll.y, 184)
        XCTAssertEqual(restored.sessionState.history.scroll.y, 640)
        XCTAssertEqual(restored.sessionState.changes.selection, ["W:Sources/App.swift"])
        XCTAssertEqual(restored.sessionState.changes.activeID, "W:Sources/App.swift")
        XCTAssertEqual(restored.sessionState.changes.listScroll.y, 92)
        XCTAssertEqual(restored.sessionState.changes.composer.summary, "feat: restore tab session state")
        XCTAssertEqual(restored.sessionState.changes.composer.details, "Keep draft and scroll across switches")
        XCTAssertTrue(restored.sessionState.changes.composer.amend)
        XCTAssertEqual(restored.sessionState.changes.diffState(for: "W:Sources/App.swift"), savedDiffState)
        XCTAssertEqual(restored.sessionState.reflog.selectedRef, "main")
        XCTAssertEqual(restored.sessionState.reflog.kindFilter, .reset)
        XCTAssertEqual(restored.sessionState.reflog.searchText, "recover")
        XCTAssertEqual(restored.sessionState.reflog.scroll.y, 220)
    }

    func testDiffViewModelSessionRestoreUsesCacheAndInvalidatesOnTokenChange() async throws {
        let repo = try await TempRepo(initialFiles: [
            "a.swift": "let a = 1\nlet b = 2\n",
            "b.swift": "let x = 10\nlet y = 20\n",
        ])
        try repo.write("a.swift", "let a = 100\nlet b = 2\n")
        try repo.write("b.swift", "let x = 10\nlet y = 200\n")

        let session = ChangesSessionState()
        let model = DiffViewModel(repo: repo.repo, source: .workingTree(path: "a.swift"), hunkEditing: true)
        model.bindSession(
            repo: repo.repo,
            source: .workingTree(path: "a.swift"),
            fileID: "W:a.swift",
            refreshToken: "W:a.swift|1|1|0|1",
            changesSession: session
        )
        // Wait for initial load to finish and populate cache.
        let deadline = Date().addingTimeInterval(5)
        while (model.isLoading || model.document == nil) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNotNil(model.document)
        XCTAssertEqual(session.diffCache.count, 1)

        // Simulate user interaction on a.swift.
        model.mode = .unified
        model.horizontalOffset = 36
        model.verticalScrollOffset = 140

        // Switch to b.swift, wait for load.
        model.bindSession(
            repo: repo.repo,
            source: .workingTree(path: "b.swift"),
            fileID: "W:b.swift",
            refreshToken: "W:b.swift|1|1|0|1",
            changesSession: session
        )
        let deadlineB = Date().addingTimeInterval(5)
        while (model.isLoading || model.document == nil) && Date() < deadlineB {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(session.diffCache.count, 2)

        // Switch back to a.swift with same refreshToken -> synchronous 0ms cache hit!
        let beforeRestoreToken = model.scrollRestoreToken
        model.bindSession(
            repo: repo.repo,
            source: .workingTree(path: "a.swift"),
            fileID: "W:a.swift",
            refreshToken: "W:a.swift|1|1|0|1",
            changesSession: session
        )
        XCTAssertFalse(model.isLoading, "Returning to an unchanged file must hit LRU DiffCache synchronously")
        XCTAssertNotNil(model.document)
        XCTAssertEqual(model.mode, .unified)
        XCTAssertEqual(model.horizontalOffset, 36)
        XCTAssertEqual(model.restoredScrollY, 140)
        XCTAssertGreaterThan(model.scrollRestoreToken, beforeRestoreToken)

        // Modify file and bump refreshToken -> cache misses and reloads updated diff.
        try repo.write("a.swift", "let a = 999\nlet b = 2\nlet c = 3\n")
        model.bindSession(
            repo: repo.repo,
            source: .workingTree(path: "a.swift"),
            fileID: "W:a.swift",
            refreshToken: "W:a.swift|2|1|0|2",
            changesSession: session
        )
        let deadlineReload = Date().addingTimeInterval(5)
        // The unhighlighted document is published before the highlighted result reaches the cache.
        while ((model.infoB?.lineCount ?? 0) != 3 || model.isLoading) && Date() < deadlineReload {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(model.infoB?.lineCount, 3)
        XCTAssertEqual(session.diffCache.count, 3)
    }

    func testDiffViewModelPrefetchWarmsSessionCache() async throws {
        let repo = try await TempRepo(initialFiles: ["hello.swift": "print(1)\n"])
        try repo.write("hello.swift", "print(2)\n")

        let session = ChangesSessionState()
        let token = "W:hello.swift|1|1|0|1"
        await DiffViewModel.prefetch(
            repo: repo.repo,
            source: .workingTree(path: "hello.swift"),
            refreshToken: token,
            hunkEditing: true,
            changesSession: session
        )
        XCTAssertEqual(session.diffCache.count, 1)

        let model = DiffViewModel(repo: repo.repo, source: .workingTree(path: "hello.swift"), hunkEditing: true)
        model.bindSession(
            repo: repo.repo,
            source: .workingTree(path: "hello.swift"),
            fileID: "W:hello.swift",
            refreshToken: token,
            changesSession: session
        )
        XCTAssertFalse(model.isLoading)
        XCTAssertNotNil(model.document)
    }

    func testRevalidateOnWindowFocusSkipsFullReloadWhenGitMetadataUnchanged() async throws {
        let repo = try await TempRepo(initialFiles: ["README.md": "v1\n"])
        let store = RepositoryStore(repo: repo.repo)
        await store.reload()
        store.startWatching()
        defer { store.stopWatching() }

        // Give the async FSEvents watcher a moment to become active.
        try await Task.sleep(for: .milliseconds(250))

        store.noteWindowResignedKey()
        let actionUnchanged = await store.revalidateOnWindowFocus()
        XCTAssertEqual(actionUnchanged, .none, "Returning quickly with active watcher and unchanged metadata should skip reload")

        // Commit externally so HEAD + branch ref change -> must escalate to fullReload.
        try repo.write("README.md", "v2\n")
        try await repo.commitAll("external commit")
        let actionAfterCommit = await store.revalidateOnWindowFocus()
        XCTAssertEqual(actionAfterCommit, .fullReload)
        XCTAssertEqual(store.commits.first?.subject, "external commit")
    }

    func testClosedTabsOnlyRetainMostRecentRepositoryStore() throws {
        let workspace = WorkspaceStore(defaults: defaults)
        var stores: [RepositoryStore] = []
        var tabs: [RepositoryTab] = []
        for i in 0..<5 {
            let dir = try makeRepoDir("closed-\(i)")
            let store = RepositoryStore(repo: GitRepository(url: dir))
            store.markLoaded()
            stores.append(store)
            tabs.append(RepositoryTab(content: .repository(url: dir, store: store, error: nil)))
        }
        workspace.adoptTabsForTesting(tabs, active: tabs[0].id)

        // Close tabs 1, 2, 3, 4 sequentially.
        for i in 1..<5 {
            workspace.closeTab(tabs[i].id)
        }
        XCTAssertEqual(workspace.closedTabs.count, 4)
        XCTAssertTrue(workspace.closedTabs.last?.store === stores[4], "Most recently closed tab keeps its store for instant reopen")
        for older in workspace.closedTabs.dropLast() {
            XCTAssertNil(older.store, "Older closed tabs release their RepositoryStore to avoid retaining dead commit graphs")
        }

        // Reopening all 4 tabs still restores them in LIFO order.
        XCTAssertTrue(workspace.reopenClosedTab())
        XCTAssertTrue(workspace.activeTab?.store === stores[4])
        XCTAssertTrue(workspace.reopenClosedTab())
        XCTAssertEqual(workspace.activeTab?.url, stores[3].repo.url.standardizedFileURL)
    }

    func testBackgroundTabsExposeProbedBadgeWithoutStore() throws {
        let dir = try makeRepoDir("lazy-bg")
        let tab = RepositoryTab(content: .repository(url: dir, store: nil, error: nil))
        XCTAssertNil(tab.store)
        XCTAssertNil(tab.branchLabel)
        XCTAssertFalse(tab.isDirty)
        XCTAssertEqual(tab.aheadCount, 0)
        XCTAssertEqual(tab.behindCount, 0)

        tab.probedBadge = GitRepository.QuickBadgeStatus(branch: "feature/lazy", isDirty: true, ahead: 2, behind: 1)
        XCTAssertNil(tab.store)
        XCTAssertEqual(tab.branchLabel, "feature/lazy")
        XCTAssertTrue(tab.isDirty)
        XCTAssertEqual(tab.aheadCount, 2)
        XCTAssertEqual(tab.behindCount, 1)
    }

    /// Reproduces the `NSRangeException` crash in `CommitGraphTableView` when rapidly switching between
    /// repositories with different commit counts (or an unloaded tab) while a commit is expanded inline at a row
    /// index exceeding the previous table's `numberOfRows`.
    func testRapidTabSwitchingWithExpandedInlineCommitNeverCrashes() async throws {
        let previousInspectorStyle = UserDefaults.standard.string(forKey: CommitInspectorStyle.storageKey)
        UserDefaults.standard.set(CommitInspectorStyle.inline.rawValue, forKey: CommitInspectorStyle.storageKey)
        defer {
            if let previousInspectorStyle {
                UserDefaults.standard.set(previousInspectorStyle, forKey: CommitInspectorStyle.storageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: CommitInspectorStyle.storageKey)
            }
        }

        let smallRepo = try await TempRepo(initialFiles: ["a.txt": "1\n"])
        try smallRepo.write("a.txt", "2\n"); try await smallRepo.commitAll("c2")

        let bigRepo = try await TempRepo(initialFiles: ["b.txt": "0\n"])
        for i in 1...45 {
            try bigRepo.write("b.txt", "\(i)\n")
            try await bigRepo.commitAll("commit \(i)")
        }

        let smallStore = RepositoryStore(repo: smallRepo.repo)
        let bigStore = RepositoryStore(repo: bigRepo.repo)
        await smallStore.reload()
        await bigStore.reload()
        XCTAssertGreaterThan(bigStore.commits.count, 40)

        // Expand an inline commit far past `smallStore`'s row count.
        bigStore.selectedCommitID = bigStore.commits[35].id
        bigStore.showCommitInspector = true

        let unloadedDir = try makeRepoDir("unloaded-tab")
        let workspace = WorkspaceStore(defaults: defaults)
        let tabSmall = RepositoryTab(content: .repository(url: smallRepo.dir, store: smallStore, error: nil))
        let tabUnloaded = RepositoryTab(content: .repository(url: unloadedDir, store: nil, error: nil))
        let tabBig = RepositoryTab(content: .repository(url: bigRepo.dir, store: bigStore, error: nil))
        workspace.adoptTabsForTesting([tabSmall, tabUnloaded, tabBig], active: tabSmall.id)

        let root = RapidSwitchTestHost(workspace: workspace)
        let hv = NSHostingView(rootView: root)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = hv
        window.orderBack(nil)
        defer { window.close() }

        func pump() async {
            for _ in 0..<3 {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
                await Task.yield()
                hv.layoutSubtreeIfNeeded()
                hv.displayIfNeeded()
            }
        }

        await pump()
        // Rapidly cycle small -> big (row 35 > 2) -> unloaded (nil) -> big (makeNSView with row 35 > 0) -> small -> big.
        let order: [UUID] = [tabBig.id, tabSmall.id, tabBig.id, tabUnloaded.id, tabBig.id, tabSmall.id, tabBig.id]
        for id in order {
            workspace.activeTabID = id
            await pump()
        }
        XCTAssertEqual(workspace.activeTabID, tabBig.id)
        XCTAssertEqual(bigStore.selectedCommitID, bigStore.commits[35].id)
    }
}

private struct RapidSwitchTestHost: View {
    @Bindable var workspace: WorkspaceStore

    var body: some View {
        RepositoryContentView(store: workspace.activeStore, workspace: workspace)
    }
}

/// Guards against the crash where git calls piled up until the app ran out of file descriptors.
@MainActor
final class GitProcessPressureTests: XCTestCase {
    /// Counts the distinct child processes seen while it runs.
    private final class ChildSampler: @unchecked Sendable {
        private let lock = NSLock()
        private var seen = Set<pid_t>()
        private var stopped = false

        init() {
            Thread.detachNewThread { [self] in
                while !isStopped {
                    var buffer = [pid_t](repeating: 0, count: 1024)
                    let n = proc_listchildpids(getpid(), &buffer, Int32(buffer.count * MemoryLayout<pid_t>.size))
                    lock.lock(); seen.formUnion(buffer.prefix(max(0, Int(n))).filter { $0 > 0 }); lock.unlock()
                    usleep(2_000)
                }
            }
        }

        private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
        var count: Int { lock.lock(); defer { lock.unlock() }; return seen.count }
        func stop() { lock.lock(); stopped = true; lock.unlock() }
    }

    private func openDescriptors() -> Int {
        (0..<getdtablesize()).reduce(0) { $0 + (fcntl($1, F_GETFD) != -1 ? 1 : 0) }
    }

    func testChangesPaneLoadsTheDiffOnce() async throws {
        let original = (0..<15_000).map { "let value\($0) = \($0)" }.joined(separator: "\n") + "\n"
        let repo = try await TempRepo(initialFiles: ["big.swift": original])
        try repo.write("big.swift", original.replacingOccurrences(of: "value7 ", with: "renamed7 "))
        let store = RepositoryStore(repo: repo.repo)
        await store.reload()
        store.sidebarSelection = .changes

        let sampler = ChildSampler()
        defer { sampler.stop() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ChangesView(store: store))
        window.orderFront(nil)
        defer { window.close() }

        try await Task.sleep(for: .seconds(4))
        XCTAssertGreaterThan(store.sessionState.changes.diffCache.count, 0, "the diff should have loaded")
        print("PRESSURE diff children:", sampler.count)
        XCTAssertLessThan(sampler.count, 15, "opening one diff must not keep starting git")
    }

    func testFinishedGitRunsReleaseTheirDescriptors() async throws {
        let repo = try await TempRepo()
        let git = repo.git
        let baseline = openDescriptors()
        let peak = Task.detached { () -> Int in
            var peak = 0
            while !Task.isCancelled {
                let open = (0..<getdtablesize()).reduce(0) { $0 + (fcntl($1, F_GETFD) != -1 ? 1 : 0) }
                peak = max(peak, open)
                usleep(5_000)
            }
            return peak
        }
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<500 { group.addTask { _ = try? await git.run(["rev-parse", "HEAD"]) } }
        }
        peak.cancel()
        let top = await peak.value
        print("PRESSURE fds baseline \(baseline) peak \(top)")
        XCTAssertLessThan(top, baseline + 256)
    }
}
