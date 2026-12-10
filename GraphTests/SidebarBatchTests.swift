import XCTest
@testable import Graph

@MainActor
final class SidebarBatchTests: XCTestCase {
    private func key(_ kind: SidebarBatchKind, _ value: String) -> SidebarBatchKey { SidebarBatchKey(kind: kind, value: value) }
    private func branch(_ name: String) -> SidebarBatchKey { key(.localBranch, "refs/heads/\(name)") }

    // MARK: - Selection

    func testClickToggleAndKindSwitch() {
        var s = SidebarMultiSelection()
        s.select(branch("a"))
        XCTAssertEqual(s.count, 1)
        XCTAssertFalse(s.isBatch)

        s.toggle(branch("b"))
        s.toggle(branch("c"))
        XCTAssertEqual(s.keys, [branch("a"), branch("b"), branch("c")])
        XCTAssertTrue(s.isBatch)

        s.toggle(branch("b"))
        XCTAssertEqual(s.keys, [branch("a"), branch("c")])

        // ⌘-clicking a row of another kind starts over with just that row.
        s.toggle(key(.tag, "refs/tags/v1"))
        XCTAssertEqual(s.keys, [key(.tag, "refs/tags/v1")])
        XCTAssertEqual(s.kind, .tag)

        s.toggle(key(.tag, "refs/tags/v1"))
        XCTAssertTrue(s.isEmpty)
        XCTAssertNil(s.kind)
    }

    func testShiftRangeStaysWithinKindAndFollowsSidebarOrder() {
        let ordered = [branch("main"), branch("a"), branch("b"), key(.worktree, "/w1"), branch("c"), branch("d")]
        var s = SidebarMultiSelection()
        s.select(branch("d"))
        s.extend(to: branch("a"), in: ordered)
        XCTAssertEqual(s.keys, [branch("a"), branch("b"), branch("c"), branch("d")])

        // A new range from the same anchor replaces the previous one.
        s.extend(to: branch("c"), in: ordered)
        XCTAssertEqual(s.keys, [branch("c"), branch("d")])

        // ⇧-click on another kind acts like a plain click.
        s.extend(to: key(.worktree, "/w1"), in: ordered)
        XCTAssertEqual(s.keys, [key(.worktree, "/w1")])
    }

    func testSelectAllRetainAndClear() {
        var s = SidebarMultiSelection()
        s.selectAll([branch("a"), branch("b"), key(.tag, "refs/tags/x")])
        XCTAssertEqual(s.keys, [branch("a"), branch("b")], "only the first key's kind is kept")

        s.retain { $0 != branch("a") }
        XCTAssertEqual(s.keys, [branch("b")])
        XCTAssertEqual(s.anchor, branch("b"))

        s.clear()
        XCTAssertTrue(s.isEmpty)
        XCTAssertNil(s.anchor)
    }

    func testRowAndItemKeysMatch() {
        let ref = GitRef(fullName: "refs/heads/feat", name: "feat", kind: .localBranch, target: "abc")
        let stash = Stash(ref: "stash@{3}", sha: "s3", message: "wip", date: .now)
        XCTAssertEqual(SidebarRow.localBranch(ref).batchKey, SidebarItem.branch(ref).batchKey)
        XCTAssertEqual(SidebarRow.stash(stash).batchKey, SidebarItem.stash(stash).batchKey)
        XCTAssertEqual(SidebarRow.stash(stash).batchKey?.value, "s3", "stashes are keyed by SHA, not their shifting index")
        XCTAssertNil(SidebarItem.history.batchKey)
    }

    // MARK: - Planning

    func testBranchPlanSkipsCurrentAndBranchesHeldElsewhere() {
        let refs = [
            GitRef(fullName: "refs/heads/main", name: "main", kind: .localBranch, target: "1", isCurrent: true, worktreePath: "/repo"),
            GitRef(fullName: "refs/heads/held", name: "held", kind: .localBranch, target: "2", worktreePath: "/other"),
            GitRef(fullName: "refs/heads/old", name: "old", kind: .localBranch, target: "3"),
        ]
        let plan = SidebarBatchPlanner.deleteBranches(refs)
        XCTAssertEqual(plan.eligible.map(\.name), ["old"])
        XCTAssertEqual(plan.skipped.map(\.name), ["main", "held"])
        XCTAssertEqual(SidebarBatchPlanner.skippedSentence(plan),
                       "Skips main (checked out), held (checked out in another worktree).")
    }

    func testWorktreePlanSkipsMainCurrentMissingAndLocked() {
        let worktrees = [
            GitWorktree(path: "/r", isMain: true),
            GitWorktree(path: "/here", isCurrent: true),
            GitWorktree(path: "/gone", prunableReason: "gone"),
            GitWorktree(path: "/locked", lockReason: ""),
            GitWorktree(path: "/ok"),
        ]
        let plan = SidebarBatchPlanner.removeWorktrees(worktrees)
        XCTAssertEqual(plan.eligible.map(\.path), ["/ok"])
        XCTAssertEqual(plan.skipped.count, 4)
    }

    func testNameListTruncates() {
        XCTAssertEqual(SidebarBatchPlanner.nameList(["a", "b"]), "a, b")
        XCTAssertEqual(SidebarBatchPlanner.nameList(["a", "b", "c", "d"], limit: 2), "a, b and 2 more")
    }

    func testGitHelpers() {
        let stashes = [0, 2, 1].map { Stash(ref: "stash@{\($0)}", sha: "s\($0)", message: "", date: .now) }
        XCTAssertEqual(GitRepository.stashDropOrder(stashes).map(\.ref), ["stash@{2}", "stash@{1}", "stash@{0}"])

        let groups = GitRepository.groupByRemote(["origin/a", "fork/x", "origin/feat/b"])
        XCTAssertEqual(groups.map(\.remote), ["fork", "origin"])
        XCTAssertEqual(groups.map(\.branches), [["x"], ["a", "feat/b"]])

        XCTAssertTrue(GitRepository.onlyMissingRemoteRefs("""
            error: unable to delete 'v1': remote ref does not exist
            error: failed to push some refs to 'origin'
            """))
        XCTAssertFalse(GitRepository.onlyMissingRemoteRefs("""
            error: unable to delete 'v1': remote ref does not exist
            error: permission denied
            """))
    }

    // MARK: - Store, against a real repository

    func testBatchDeleteBranchesReportsUnmergedAndUndoRestoresAll() async throws {
        let t = try await TempRepo()
        try await t.g("branch", "merged-1")
        try await t.g("branch", "merged-2")
        try await t.g("checkout", "-q", "-b", "unmerged")
        try t.write("b.txt", "two\n")
        try await t.commitAll("unmerged work")
        try await t.g("checkout", "-q", "main")

        let store = RepositoryStore(repo: t.repo)
        await store.reload()
        let picked = store.localBranches.filter { ["merged-1", "merged-2", "unmerged"].contains($0.name) }
        XCTAssertEqual(picked.count, 3)

        await store.deleteBranches(picked, force: false)
        XCTAssertEqual(Set(store.localBranches.map(\.name)), ["main", "unmerged"])
        XCTAssertEqual(store.toast?.kind, .error)
        XCTAssertTrue(store.toast?.message.contains("Not fully merged: unmerged") == true, store.toast?.message ?? "")
        XCTAssertTrue(store.toast?.actions.contains(.followUp("Force Delete 1")) == true)

        // One Undo restores both branches that were deleted.
        let undo = try XCTUnwrap(store.undoStack.latest)
        guard case .deleteBranches(_, let deleted, _) = undo else { return XCTFail("expected one grouped undo, got \(undo)") }
        XCTAssertEqual(deleted.map(\.name), ["merged-1", "merged-2"])
        await store.undo(undo)
        XCTAssertEqual(Set(store.localBranches.map(\.name)), ["main", "merged-1", "merged-2", "unmerged"])

        // The toast's follow-up force-deletes what was left.
        let unmerged = store.localBranches.filter { $0.name == "unmerged" }
        await store.deleteBranches(unmerged + store.localBranches.filter { $0.name == "merged-1" }, force: true)
        XCTAssertEqual(Set(store.localBranches.map(\.name)), ["main", "merged-2"])
        XCTAssertEqual(store.toast?.kind, .success)
    }

    func testSelectMergedNeverPicksDefaultBranchesFromAFeatureBranch() async throws {
        let t = try await TempRepo()
        try await t.g("branch", "develop")
        try await t.g("branch", "done")
        try await t.g("checkout", "-q", "-b", "feature")
        try t.write("b.txt", "two\n")
        try await t.commitAll("feature work")
        try await t.g("branch", "trunk-like")
        // `release` is what origin/HEAD points at here.
        try await t.g("branch", "release")
        try await t.g("update-ref", "refs/remotes/origin/release", "HEAD")
        try await t.g("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/release")

        let store = RepositoryStore(repo: t.repo)
        await store.reload()
        await store.selectMergedBranches()
        let selected = store.batchRefs(store.sidebarBatch, kind: .localBranch).map(\.name)
        XCTAssertEqual(Set(selected), ["done", "trunk-like"])
    }

    func testMergedBranchesQuery() async throws {
        let t = try await TempRepo()
        try await t.g("branch", "done")
        try await t.g("checkout", "-q", "-b", "wip")
        try t.write("b.txt", "two\n")
        try await t.commitAll("wip")
        try await t.g("checkout", "-q", "main")

        let merged = try await t.repo.mergedLocalBranches()
        XCTAssertEqual(merged, ["main", "done"])
    }

    func testBatchDropStashesDropsTheChosenOnesAndUndoRestoresThem() async throws {
        let t = try await TempRepo()
        for i in 0..<4 {
            try t.write("a.txt", "change \(i)\n")
            try await t.g("stash", "push", "-q", "-m", "s\(i)")
        }
        let store = RepositoryStore(repo: t.repo)
        await store.reload()
        // Newest first: stash@{0} = s3 … stash@{3} = s0.
        XCTAssertEqual(store.stashes.map(\.message).map { $0.components(separatedBy: ": ").last ?? $0 }, ["s3", "s2", "s1", "s0"])

        let picked = [store.stashes[0], store.stashes[2]]
        await store.dropStashes(picked)
        let left = store.stashes.map { $0.message.components(separatedBy: ": ").last ?? $0.message }
        XCTAssertEqual(left, ["s2", "s0"])
        XCTAssertEqual(store.toast?.kind, .success)

        let undo = try XCTUnwrap(store.undoStack.latest)
        await store.undo(undo)
        // Restored stashes come back on top, like the single-stash undo.
        XCTAssertEqual(store.stashes.map { $0.message.components(separatedBy: ": ").last ?? $0.message },
                       ["s3", "s1", "s2", "s0"])
    }

    func testBatchRemoveWorktreesLeavesDirtyOneUntilForced() async throws {
        let t = try await TempRepo()
        var paths: [String] = []
        for name in ["wt-a", "wt-b", "wt-dirty"] {
            let path = t.root.appendingPathComponent(name).path
            try await t.repo.addWorktree(at: path, source: .newBranch(name: name, start: "main", track: false))
            paths.append(path)
        }
        try "edit\n".write(toFile: paths[2] + "/a.txt", atomically: true, encoding: .utf8)

        let store = RepositoryStore(repo: t.repo)
        await store.reload()
        let linked = store.worktrees.filter { !$0.isMain }
        XCTAssertEqual(linked.count, 3)

        await store.removeWorktrees(linked, force: false)
        XCTAssertEqual(store.worktrees.filter { !$0.isMain }.map(\.name), ["wt-dirty"])
        XCTAssertEqual(store.toast?.kind, .error)
        XCTAssertTrue(store.toast?.actions.contains(.followUp("Force Remove 1")) == true)

        await store.removeWorktrees(store.worktrees.filter { !$0.isMain }, force: true)
        XCTAssertTrue(store.worktrees.allSatisfy(\.isMain))
    }

    func testBatchDeleteLocalTags() async throws {
        let t = try await TempRepo()
        for name in ["v1", "v2", "v3"] { try await t.g("tag", name) }
        let store = RepositoryStore(repo: t.repo)
        await store.reload()
        let picked = store.refs.filter { $0.kind == .tag && $0.name != "v2" }
        await store.deleteTags(picked, alsoRemote: false)
        XCTAssertEqual(store.refs.filter { $0.kind == .tag }.map(\.name), ["v2"])
    }

    func testBatchDeleteRemoteBranchesUsesOnePushPerRemote() async throws {
        let t = try await TempRepo()
        let bare = try await t.addRemote()
        for name in ["r1", "r2", "keep"] {
            try await t.g("push", "-q", "origin", "main:refs/heads/\(name)")
        }
        try await t.g("fetch", "-q", "origin")
        let store = RepositoryStore(repo: t.repo)
        await store.reload()
        let picked = store.refs.filter { ["origin/r1", "origin/r2"].contains($0.name) }
        XCTAssertEqual(picked.count, 2)

        await store.deleteRemoteBranches(picked)
        let remaining = try await bare.run(["for-each-ref", "--format=%(refname:short)", "refs/heads"])
        XCTAssertEqual(Set(remaining.split(separator: "\n").map(String.init)), ["main", "keep"])
        XCTAssertFalse(store.refs.contains { $0.name == "origin/r1" || $0.name == "origin/r2" })
    }
}
