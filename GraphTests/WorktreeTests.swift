import XCTest
@testable import Graph

@MainActor
final class WorktreeTests: XCTestCase {
    func testParsesPorcelainRecords() {
        let records = [
            ["worktree /code/app", "HEAD aaaaaaaaaaaa", "branch refs/heads/main"],
            ["worktree /code/det", "HEAD bbbbbbbbbbbb", "detached", "locked on usb"],
            ["worktree /code/gone", "HEAD cccccccccccc", "branch refs/heads/feature/x",
             "prunable gitdir file points to non-existent location"],
            ["worktree /code/with space", "HEAD dddddddddddd", "detached", "locked"],
        ]
        let out = records.map { $0.map { $0 + "\0" }.joined() + "\0" }.joined()

        let parsed = GitRepository.parseWorktrees(out)

        XCTAssertEqual(parsed.map(\.path), ["/code/app", "/code/det", "/code/gone", "/code/with space"])
        XCTAssertEqual(parsed.map(\.isMain), [true, false, false, false])
        XCTAssertEqual(parsed.map(\.branch), ["main", nil, "feature/x", nil])
        XCTAssertEqual(parsed.map(\.lockReason), [nil, "on usb", nil, ""])
        XCTAssertEqual(parsed.map(\.isPrunable), [false, false, true, false])
        XCTAssertEqual(parsed[1].refLabel, "bbbbbbbb")
    }

    /// A removed worktree leaves callers with a folder that no longer exists.
    func testGitInMissingFolderFailsWithoutStarvingLaterCalls() async throws {
        let gone = GitRunner(workingDirectory: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"))
        for _ in 0..<80 {
            do { try await gone.run(["status"]); XCTFail("expected a launch failure") } catch is GitError {}
        }
        let t = try await TempRepo()
        let list = try await t.repo.worktrees()
        XCTAssertEqual(list.count, 1)
    }

    func testAddLockRemoveAndPrune() async throws {
        let t = try await TempRepo()
        try await t.g("branch", "topic")
        let topic = t.root.appendingPathComponent("wt topic").path
        try await t.repo.addWorktree(at: topic, source: .existingBranch("topic"))
        let fresh = t.root.appendingPathComponent("wt-new").path
        try await t.repo.addWorktree(at: fresh, source: .newBranch(name: "fresh", start: "main", track: false))
        let detached = t.root.appendingPathComponent("wt-det").path
        try await t.repo.addWorktree(at: detached, source: .detached("HEAD"))

        var list = try await t.repo.worktrees()
        XCTAssertEqual(list.count, 4)
        XCTAssertEqual(list.filter(\.isCurrent).map(\.isMain), [true])
        XCTAssertEqual(Set(list.compactMap(\.branch)), ["main", "topic", "fresh"])

        // Seen from a linked worktree, that one is current and `main` is held elsewhere.
        let linked = GitRepository(url: URL(fileURLWithPath: topic))
        let fromLinked = try await linked.worktrees()
        XCTAssertEqual(fromLinked.first(where: \.isCurrent)?.branch, "topic")
        let refs = try await linked.refs()
        XCTAssertEqual(refs.first { $0.name == "main" }?.isCheckedOutElsewhere, true)
        XCTAssertEqual(refs.first { $0.name == "topic" }?.isCheckedOutElsewhere, false)

        for op in ["checkout", "delete"] {
            do {
                if op == "checkout" { try await t.repo.checkout("topic") }
                else { try await t.repo.deleteBranch("topic", force: true) }
                XCTFail("\(op) of a held branch should fail")
            } catch let error as GitError {
                XCTAssertEqual(error.failure, .branchInWorktree, error.stderr)
            }
        }

        // Uncommitted files block a plain removal.
        try "new".write(toFile: topic + "/untracked.txt", atomically: true, encoding: .utf8)
        let dirty = try await linked.hasUncommittedChanges()
        XCTAssertTrue(dirty)
        do { try await t.repo.removeWorktree(at: topic); XCTFail("expected refusal") } catch is GitError {}
        try await t.repo.removeWorktree(at: topic, force: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: topic))

        try await t.repo.lockWorktree(at: fresh)
        list = try await t.repo.worktrees()
        XCTAssertEqual(list.first { $0.branch == "fresh" }?.isLocked, true)
        try await t.repo.unlockWorktree(at: fresh)

        try FileManager.default.removeItem(atPath: detached)
        list = try await t.repo.worktrees()
        XCTAssertEqual(list.filter(\.isPrunable).count, 1)
        try await t.repo.pruneWorktrees()
        list = try await t.repo.worktrees()
        XCTAssertEqual(list.count, 2)
    }

    func testReviewOfRemoteBranchTracksIt() async throws {
        let t = try await TempRepo()
        _ = try await t.addRemote()
        try await t.g("push", "-q", "origin", "main:feature/x")
        try await t.g("fetch", "-q")
        let path = t.root.appendingPathComponent("review").path
        try await t.repo.addWorktree(at: path, source: .newBranch(name: "feature/x", start: "origin/feature/x", track: true))
        let refs = try await t.repo.refs()
        XCTAssertEqual(refs.first { $0.fullName == "refs/heads/feature/x" }?.upstream, "origin/feature/x")
    }

    func testStoreOpensHeldBranchInTabAndClosesItOnRemoval() async throws {
        let t = try await TempRepo()
        try await t.g("branch", "topic")
        let path = t.root.appendingPathComponent("wt").path
        try await t.repo.addWorktree(at: path, source: .existingBranch("topic"))

        let suite = "graph-worktree-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = WorkspaceStore(defaults: defaults)
        let store = RepositoryStore(repo: t.repo)
        let tab = RepositoryTab(content: .repository(url: t.dir, store: store, error: nil))
        workspace.adoptTabsForTesting([tab], active: tab.id)
        await store.reload()

        await store.checkout(.local("topic"))
        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertEqual(workspace.activeTab?.url?.lastPathComponent, "wt")
        XCTAssertEqual(store.status.branch, "main")

        // Opening it again selects the same tab.
        store.openWorktree(at: path)
        XCTAssertEqual(workspace.tabs.count, 2)

        let worktree = try XCTUnwrap(store.worktrees.first { $0.branch == "topic" })
        await store.removeWorktree(worktree, force: false)
        XCTAssertEqual(workspace.tabs.map(\.id), [tab.id])
        XCTAssertEqual(store.worktrees.count, 1)
    }

    func testSuggestedFolderName() {
        XCTAssertEqual(WorktreeEditorSheet.folderName(repository: "app", label: "feature/login"), "app-feature-login")
        XCTAssertEqual(WorktreeEditorSheet.folderName(repository: "app", label: ""), "")
    }
}
