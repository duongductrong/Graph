import XCTest
import AppKit
@testable import Graph

/// The graph side of drag and drop: what a press picks up, what a drag is over, and what it costs per mouse move.
@MainActor
final class GraphDragControllerTests: XCTestCase {
    private let width: CGFloat = 900
    private let columns = ColumnLayout(showGraph: true, graphWidth: 70, showDate: true, showAuthor: true)

    private func ref(_ name: String, _ kind: RefKind, _ sha: String, current: Bool = false) -> GitRef {
        let prefix = kind == .localBranch ? "refs/heads/" : kind == .remoteBranch ? "refs/remotes/" : "refs/tags/"
        return GitRef(fullName: prefix + name, name: name, kind: kind, target: sha, isCurrent: current)
    }

    private func history(count: Int = 3) -> HistoryModel {
        var commits: [Commit] = []
        for i in 0..<count {
            let sha = String(format: "%040x", count - i)
            var refs: [GitRef] = []
            if i == 0 { refs = [ref("main", .localBranch, sha, current: true)] }
            if i == 1 { refs = [ref("feature", .localBranch, sha), ref("origin/feature", .remoteBranch, sha)] }
            if i == 2 { refs = [ref("v1", .tag, sha)] }
            commits.append(Commit(id: sha, parents: i + 1 < count ? [String(format: "%040x", count - i - 1)] : [],
                                  authorName: "A", authorEmail: "a@x", date: .init(timeIntervalSince1970: 0),
                                  subject: "commit \(i)", body: "", refs: refs))
        }
        return HistoryModel.build(commits: commits, head: commits[0].id, paletteSize: Palette.lanes.count)
    }

    private func snapshot(_ h: HistoryModel) -> CommitGraphTableSnapshot {
        CommitGraphTableSnapshot(commits: h.rows, commitsVersion: 1, indexByID: h.indexByID, uncommitted: nil,
                                 columns: columns, selectedCommitID: nil, headSHA: h.rows[0].id, scrollRequest: nil,
                                 focusListToken: 0)
    }

    private func actions(context: GraphDropContext?) -> CommitGraphTableActions {
        CommitGraphTableActions(
            onSelectUncommitted: {}, onClickCommit: { _ in }, onMoveSelection: { _ in },
            onToggleInspectorOrSelectFirst: {}, onEscape: { false }, onCheckoutDetached: { _ in },
            onCheckoutBadge: { _, _ in }, onCreateBranch: { _ in }, onCreateTag: { _ in }, onCherryPick: { _ in },
            onRevert: { _ in }, onReset: { _, _ in }, onHardReset: { _ in }, onUndoLastCommit: {}, onCopy: { _ in },
            dropContext: { context })
    }

    /// A point on the first badge of `row` whose label is `label`.
    private func point(onBadge label: String, of row: CommitRowModel) throws -> CGPoint {
        for x in stride(from: CGFloat(0), to: width, by: 1) {
            let p = CGPoint(x: x, y: 10)
            if case .badge(let b)? = CommitGraphRowRenderer.badgeHit(at: p, row: row, columns: columns, rowWidth: width),
               b.label == label { return p }
        }
        throw XCTSkip("badge \(label) not laid out")
    }

    private let context = GraphDropContext(repositoryPath: "/repo", currentBranch: "main",
                                           headSHA: String(format: "%040x", 3))

    func testPressOnABadgeDragsTheRefAndElsewhereTheCommit() throws {
        let h = history(), snap = snapshot(h), drag = GraphDragController()
        let feature = try point(onBadge: "feature", of: h.rows[1])
        let start = drag.begin(row: 1, point: feature, rowWidth: width, snapshot: snap, actions: actions(context: context))
        XCTAssertEqual(start?.payload.item, .branch(name: "feature", sha: h.rows[1].id))
        XCTAssertEqual(start?.payload.repositoryPath, "/repo")
        XCTAssertGreaterThan(start?.image.size.width ?? 0, 20)

        let body = CGPoint(x: width - 40, y: 10)
        XCTAssertEqual(drag.begin(row: 2, point: body, rowWidth: width, snapshot: snap, actions: actions(context: context))?.payload.item,
                       .commit(sha: h.rows[2].id, subject: "commit 2"))
        // Drag and drop off (no context): nothing is picked up.
        XCTAssertNil(drag.begin(row: 1, point: feature, rowWidth: width, snapshot: snap, actions: actions(context: nil)))
    }

    func testDragOverTargetsOnlyWhereADropIsPossible() throws {
        let h = history(), snap = snapshot(h), drag = GraphDragController(), acts = actions(context: context)
        drag.enter(actions: acts)
        let payload = GraphDragPayload(repositoryPath: "/repo", item: .branch(name: "feature", sha: h.rows[1].id))

        let main = try point(onBadge: "main", of: h.rows[0])
        let hit = drag.update(payload: payload, row: 0, point: main, rowWidth: width, snapshot: snap, actions: acts)
        XCTAssertEqual(hit?.target, .branch(name: "main", sha: h.rows[0].id))
        XCTAssertNotNil(hit?.minX)
        // Until git has said which action is the default, the hint names the target.
        XCTAssertEqual(hit?.hint, "main")

        // Tags aren't targets; its own commit isn't either.
        let tag = try point(onBadge: "v1", of: h.rows[2])
        XCTAssertNil(drag.update(payload: payload, row: 2, point: tag, rowWidth: width, snapshot: snap, actions: acts))
        XCTAssertNil(drag.update(payload: payload, row: 1, point: CGPoint(x: width - 40, y: 10), rowWidth: width,
                                 snapshot: snap, actions: acts))
        // Another repository's drag is refused.
        let foreign = GraphDragPayload(repositoryPath: "/other", item: payload.item)
        XCTAssertNil(drag.update(payload: foreign, row: 0, point: main, rowWidth: width, snapshot: snap, actions: acts))
    }

    func testBusyRepositoryRefusesMutatingDrops() throws {
        let h = history(), snap = snapshot(h), drag = GraphDragController()
        var busy = context
        busy.isBusy = true
        let acts = actions(context: busy)
        drag.enter(actions: acts)
        let payload = GraphDragPayload(repositoryPath: "/repo", item: .branch(name: "feature", sha: h.rows[1].id))
        let hit = drag.update(payload: payload, row: 0, point: try point(onBadge: "main", of: h.rows[0]), rowWidth: width,
                              snapshot: snap, actions: acts)
        // Outlined with the reason, but nothing can drop.
        XCTAssertEqual(hit?.accepted, false)
        XCTAssertEqual(hit?.hint, "Wait for the running operation to finish")
    }

    /// Every mouse move of a drag runs `update`: it must stay far inside a 120 Hz frame (8.3 ms).
    func testDragUpdateIsCheapOnALargeHistory() throws {
        let h = history(count: 50_000), snap = snapshot(h), drag = GraphDragController(), acts = actions(context: context)
        drag.enter(actions: acts)
        let payload = GraphDragPayload(repositoryPath: "/repo", item: .commit(sha: h.rows[1].id, subject: "s"))
        let main = try point(onBadge: "main", of: h.rows[0])
        let iterations = 5_000
        let start = ContinuousClock.now
        for i in 0..<iterations {
            let row = i % 2 == 0 ? 0 : 1 + (i % 40_000)
            _ = drag.update(payload: payload, row: row, point: i % 2 == 0 ? main : CGPoint(x: 400, y: 10), rowWidth: width,
                            snapshot: snap, actions: acts)
        }
        let perCall = (ContinuousClock.now - start) / iterations
        XCTAssertLessThan(perCall, .milliseconds(1), "drag update took \(perCall) per mouse move")
    }
}

/// The git side: what the drop menu's actions do to a real repository.
final class GraphDropGitTests: XCTestCase {
    private func sha(_ t: TempRepo, _ rev: String) async throws -> String {
        try await t.g("rev-parse", rev).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func testMoveBranchChecksTheOldValueAndRefusesTheCurrentBranch() async throws {
        let t = try await TempRepo()
        let first = try await t.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        try await t.g("branch", "feature")
        try t.write("b.txt", "b\n")
        try await t.commitAll("second")
        let second = try await t.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)

        try await t.repo.moveBranch("feature", to: second, expected: first)
        let feature1 = try await sha(t, "feature")
        XCTAssertEqual(feature1, second)

        // The branch moved since the graph was drawn: left alone.
        do { try await t.repo.moveBranch("feature", to: first, expected: first); XCTFail("expected refusal") } catch is GitError {}
        let feature2 = try await sha(t, "feature")
        XCTAssertEqual(feature2, second)

        do { try await t.repo.moveBranch("main", to: first, expected: second); XCTFail("expected refusal") } catch let e as GitError {
            XCTAssertTrue(e.stderr.contains("checked out"), e.stderr)
        }
    }

    /// `update-ref` alone would move another worktree's HEAD under its files.
    func testMoveBranchRefusesABranchCheckedOutInAnotherWorktree() async throws {
        let t = try await TempRepo()
        let first = try await sha(t, "HEAD")
        let other = t.root.appendingPathComponent("wt")
        try await t.g("worktree", "add", "-q", "-b", "feature", other.path)
        try t.write("b.txt", "b\n")
        try await t.commitAll("second")
        let second = try await sha(t, "HEAD")
        do { try await t.repo.moveBranch("feature", to: second, expected: first); XCTFail("expected refusal") } catch let e as GitError {
            XCTAssertTrue(e.stderr.contains("another worktree"), e.stderr)
        }
        let feature = try await sha(t, "feature")
        XCTAssertEqual(feature, first)
    }

    func testMergeModes() async throws {
        let t = try await TempRepo()
        try await t.g("checkout", "-q", "-b", "feature")
        try t.write("f.txt", "f\n")
        try await t.commitAll("feature")
        try await t.g("checkout", "-q", "main")

        try await t.repo.merge("feature", noFastForward: true)
        let parents = try await t.g("rev-list", "--parents", "-n", "1", "HEAD").split(separator: " ")
        XCTAssertEqual(parents.count, 3, "a merge commit has two parents")

        try await t.g("checkout", "-q", "-b", "side", "HEAD~1")
        try t.write("s.txt", "s\n")
        try await t.commitAll("side")
        try await t.g("checkout", "-q", "main")
        do { try await t.repo.merge("side", fastForwardOnly: true); XCTFail("expected refusal") } catch is GitError {}
    }

    func testPushBranchSetsUpstreamOnce() async throws {
        let t = try await TempRepo()
        _ = try await t.addRemote()
        try await t.g("branch", "feature")
        try await t.repo.push(branch: "feature", remote: "origin")
        let upstream = try await t.repo.upstream(of: "feature")
        XCTAssertEqual(upstream, "origin/feature")
    }

    @MainActor
    func testStoreMoveBranchOffersUndoAndFactsReflectAncestry() async throws {
        let t = try await TempRepo()
        let first = try await t.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        try await t.g("branch", "feature")
        try t.write("b.txt", "b\n")
        try await t.commitAll("second")
        let second = try await t.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        let store = RepositoryStore(repo: t.repo)
        await store.reload()

        let facts = await store.graphDropFacts(for: .branch(name: "feature", sha: first), on: .branch(name: "main", sha: second))
        XCTAssertEqual(facts, GraphDropFacts(targetContainsSource: true, sourceContainsTarget: false))
        XCTAssertEqual(store.graphDropContext.currentBranch, "main")

        await store.moveBranch("feature", to: second, from: first)
        let feature3 = try await sha(t, "feature")
        XCTAssertEqual(feature3, second)
        let undo = try XCTUnwrap(store.undoStack.latest)
        XCTAssertEqual(store.toast?.actions, [.undoAction(undo.id)])

        await store.undo(undo)
        let feature4 = try await sha(t, "feature")
        XCTAssertEqual(feature4, first)
        XCTAssertTrue(store.undoStack.isEmpty)
    }
}
