import Observation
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

    func testRefsRespectGitShortNamesForAnnotatedTagAndBranchCollision() async throws {
        let t = try await TempRepo()
        try await t.g("branch", "release")
        try await t.g("tag", "-a", "release", "-m", "version")
        let refs = try await t.repo.refs()
        let names = try await t.g("for-each-ref", "--format=%(refname:short)", "refs/heads", "refs/tags")
        XCTAssertEqual(refs.map(\.name), names.split(separator: "\n").map(String.init))
        XCTAssertEqual(Set(refs.map(\.name)).count, 3)
        XCTAssertEqual(Set(refs.map(\.target)).count, 1)
    }

    func testRefRecordKeepsPathTrackingAndPeeledTarget() {
        let path = "/tmp/đổi tên\nline\u{1f}two"
        let rows = [
            ["refs/heads/v1", "heads/v1", "sha", "", "*", "origin/v1", "ahead 2, behind 3", "", path],
            ["refs/remotes/origin/HEAD", "origin", "sha", "", " ", "", "", "refs/remotes/origin/main", ""],
            ["refs/tags/v1", "tags/v1", "object", "peeled", " ", "", "", "", ""],
        ]
        let data = Data(rows.map { $0.joined(separator: "\u{1f}") + "\0\n" }.joined().utf8)
        let refs = GitRepository.parseRefs(data)
        XCTAssertEqual(refs, [
            GitRef(fullName: "refs/heads/v1", name: "heads/v1", kind: .localBranch, target: "sha",
                   isCurrent: true, upstream: "origin/v1", ahead: 2, behind: 3, worktreePath: path),
            GitRef(fullName: "refs/tags/v1", name: "tags/v1", kind: .tag, target: "peeled")
        ])
        XCTAssertTrue(GitRepository.parseRefs(Data()).isEmpty)
    }

    func testCheckCancellationAndManualRefreshInvalidateRecentStatus() async throws {
        let t = try await TempRepo()
        let store = RepositoryStore(repo: t.repo)
        let folder = t.root.appendingPathComponent("review")
        try await t.repo.addWorktree(at: folder.path, source: .detached("HEAD"))
        await store.reload()
        let linked = try XCTUnwrap(store.worktrees.first(where: \.canOpen))
        let cancelled = Task { await store.checkWorktreeChanges(linked) }
        cancelled.cancel()
        await cancelled.value
        XCTAssertNil(store.worktreeDirty[linked.path])
        await store.checkWorktreeChanges(linked)
        XCTAssertEqual(store.worktreeDirty[linked.path], false)
        try Data("new".utf8).write(to: folder.appendingPathComponent("untracked"))
        store.worktreeLastChecked[linked.path] = .now
        await store.checkWorktreeChanges(linked, reuseRecent: true)
        XCTAssertEqual(store.worktreeDirty[linked.path], false)
        await store.reload(forceWorktreeCheck: true)
        XCTAssertNil(store.worktreeLastChecked[linked.path])
        await store.checkWorktreeChanges(linked, reuseRecent: true)
        XCTAssertEqual(store.worktreeDirty[linked.path], true)
    }
}

extension WorktreeTests {
    func testPartitionedRefsMatchSingleQueryWithAmbiguityAndOwnership() async throws {
        let t = try await TempRepo()
        _ = try await t.addRemote()
        try await t.g("branch", "origin/main")
        try await t.g("tag", "-a", "main", "-m", "annotated")
        try await t.g("update-ref", "refs/custom/main", "HEAD")
        try await t.g("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
        try await t.g("branch", "topic/HEAD", "refs/heads/main")
        try await t.g("tag", "-a", "release/HEAD", "-m", "annotated HEAD suffix", "refs/heads/main")
        try await t.g("update-ref", "refs/remotes/origin/topic/HEAD", "refs/heads/main")
        try await t.g("branch", "team/feature", "HEAD")
        try await t.repo.addWorktree(at: t.root.appendingPathComponent("linked").path, source: .existingBranch("team/feature"))
        try await t.g("pack-refs", "--all")
        try t.write("a.txt", "two")
        try await t.commitAll("ahead")
        for strict in ["true", "false"] {
            try await t.g("config", "core.warnAmbiguousRefs", strict)
            let expected = try await t.repo.refs()
            let raw = try await t.g("for-each-ref", "--format=%(refname)", "refs/heads", "refs/remotes", "refs/tags")
            XCTAssertEqual(expected.map(\.fullName), raw.split(separator: "\n").map(String.init)
                .filter { $0 != "refs/remotes/origin/HEAD" })
            let split = try await t.repo.partitionedRefs()
            XCTAssertEqual(split, expected)
            XCTAssertEqual(split.first(where: \.isCurrent)?.ahead, 1)
            XCTAssertEqual(split.filter(\.isCheckedOutElsewhere).count, 1)
            let index = SidebarRefIndex.build(refs: split)
            let symbolicTarget = try await t.g("symbolic-ref", "refs/remotes/origin/HEAD")
            XCTAssertEqual(symbolicTarget.trimmingCharacters(in: .newlines), "refs/remotes/origin/main")
            XCTAssertFalse(index.rebaseNames.contains("origin/HEAD"))
            for fullName in ["refs/heads/topic/HEAD", "refs/remotes/origin/topic/HEAD", "refs/tags/release/HEAD"] {
                let ref = try XCTUnwrap(split.first { $0.fullName == fullName })
                let picked = try XCTUnwrap(index.rebaseNames.first { $0 == ref.name })
                let commit = try await t.g("rev-parse", "--verify", "-q", "\(picked)^{commit}")
                XCTAssertEqual(commit.trimmingCharacters(in: .newlines), ref.target)
            }
        }
    }

    func testDirtyChecksCoalesceCancelAndInvalidateWithoutReleasingBusySlot() async {
        var started = [String]()
        var gates = [CheckedContinuation<Bool, Never>]()
        let queue = WorktreeChecks(workers: 2) { path in
            started.append(path)
            return await withCheckedContinuation { gates.append($0) }
        }
        let first = Task { await queue.read(path: "one", version: 1) }
        let second = Task { await queue.read(path: "two", version: 1) }
        while gates.count < 2 { await Task.yield() }
        let duplicate = Task { await queue.read(path: "one", version: 1) }
        let gone = Task { await queue.read(path: "gone", version: 1) }
        await Task.yield()
        gone.cancel()
        first.cancel()
        let cancelled = await gone.value
        XCTAssertNil(cancelled)
        _ = await first.value
        XCTAssertEqual(queue.launches, 2)
        gates[started.firstIndex(of: "one")!].resume(returning: true)
        let shared = await duplicate.value
        XCTAssertEqual(shared, true)
        queue.invalidate()
        let obsolete = await second.value
        XCTAssertNil(obsolete)
        let fresh = Task { await queue.read(path: "two", version: 2) }
        while gates.count < 3 { await Task.yield() }
        gates[started.firstIndex(of: "two")!].resume(returning: true)
        gates[2].resume(returning: false)
        let current = await fresh.value
        XCTAssertEqual(current, false)
        XCTAssertEqual(queue.launches, 3)
        XCTAssertFalse(started.contains("gone"))
    }

    func testFailedDirtyCheckIsRetriedAndIncludesUntrackedDespiteConfig() async throws {
        let t = try await TempRepo()
        let store = RepositoryStore(repo: t.repo)
        let folder = t.root.appendingPathComponent("not-yet")
        let worktree = GitWorktree(path: folder.path)
        await store.checkWorktreeChanges(worktree, reuseRecent: true)
        XCTAssertNil(store.worktreeLastChecked[folder.path])
        XCTAssertNil(store.worktreeDirty[folder.path])
        try await t.repo.addWorktree(at: folder.path, source: .detached("HEAD"))
        try await t.g("config", "status.showUntrackedFiles", "no")
        try Data().write(to: folder.appendingPathComponent("new"))
        await store.checkWorktreeChanges(worktree, reuseRecent: true)
        XCTAssertEqual(store.worktreeDirty[folder.path], true)
        XCTAssertEqual(store.worktreeChecks.launches, 2)
    }
}

extension WorktreeTests {
    func testTransientRowsCancelIndependentlyBeforeLaunch() async throws {
        let t = try await TempRepo()
        let store = RepositoryStore(repo: t.repo)
        let link = GitWorktree(path: t.dir.path)
        func row() -> Task<Void, Never> {
            Task { await store.checkWorktreeChanges(link, reuseRecent: true) }
        }
        store.sessionState.sidebar.scroll.lastMovement = .now
        let transient = row()
        try await Task.sleep(for: .milliseconds(5))
        transient.cancel()
        await transient.value
        XCTAssertEqual(store.worktreeChecks.launches, 0)
        store.sessionState.sidebar.scroll.lastMovement = .now
        let obsolete = row()
        try await Task.sleep(for: .milliseconds(5))
        store.invalidateWorktreeChecks()
        await obsolete.value
        XCTAssertEqual(store.worktreeChecks.launches, 0)
        store.sessionState.sidebar.scroll.lastMovement = .now
        let first = row()
        let second = row()
        try await Task.sleep(for: .milliseconds(5))
        first.cancel()
        await first.value
        await second.value
        XCTAssertEqual(store.worktreeChecks.launches, 1)
        XCTAssertEqual(store.worktreeDirty[link.path], false)
        try await t.g("mv", "a.txt", "renamed.txt")
        await store.checkWorktreeChanges(link)
        XCTAssertEqual(store.worktreeDirty[link.path], true)
    }
}

extension WorktreeTests {
    func testStoppedScrollAndCacheExpiryStillFindUntracked() async throws {
        let t = try await TempRepo()
        let path = t.root.appendingPathComponent("linked")
        try await t.repo.addWorktree(at: path.path, source: .detached("HEAD"))
        try await t.g("config", "status.showUntrackedFiles", "no")
        let store = RepositoryStore(repo: t.repo)
        let links = try await t.repo.worktrees()
        let link = try XCTUnwrap(links.first(where: \.canOpen))
        store.sessionState.sidebar.scroll.lastMovement = .now.advanced(by: .milliseconds(-100))
        // A stationary row must bypass even a very long test delay.
        store.worktreeChecks.scrollDelay = .seconds(20)
        let row = Task { await store.checkWorktreeChanges(link, reuseRecent: true) }
        for _ in 0..<200 where store.worktreeChecks.launches == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(store.worktreeChecks.launches, 1)
        if store.worktreeChecks.launches == 0 { row.cancel() }
        await row.value
        XCTAssertEqual(store.worktreeDirty[link.path], false)
        try Data().write(to: path.appendingPathComponent("new"))
        await store.checkWorktreeChanges(link, reuseRecent: true)
        XCTAssertEqual(store.worktreeChecks.launches, 1)
        store.worktreeLastChecked[link.path] = .now.advanced(by: .seconds(-3))
        store.worktreeChecks.scrollDelay = .milliseconds(80)
        store.sessionState.sidebar.scroll.lastMovement = .now
        let first = Task { await store.checkWorktreeChanges(link, reuseRecent: true) }
        let second = Task { await store.checkWorktreeChanges(link, reuseRecent: true) }
        try await Task.sleep(for: .milliseconds(5))
        second.cancel()
        await second.value
        await first.value
        XCTAssertEqual(store.worktreeChecks.launches, 2)
        XCTAssertEqual(store.worktreeDirty[link.path], true)
        XCTAssertTrue(store.worktreeChecks.isIdle)
    }
}

extension WorktreeTests {
    func testRemotePartitionsRequireBalancedBoundedByteExactNames() {
        func names(_ suffixes: [String]) -> [ArraySlice<UInt8>] {
            Array(suffixes.map { "refs/remotes/origin/" + $0 + "\n" }.joined().utf8).split(separator: 10)
        }
        let list = names(["a/1", "a/2", "b/1", "b/2", "c/1", "c/2"])
        XCTAssertEqual(GitRepository.remoteGroups(list), [["refs/remotes/origin/a"],
                                                         ["refs/remotes/origin/b"], ["refs/remotes/origin/c"]])
        XCTAssertNil(GitRepository.remoteGroups(names(["a/1","a/2","a/3","b/1","c/1"])))
        XCTAssertNil(GitRepository.remoteGroups(names((0...256).map(String.init))))
        XCTAssertNil(GitRepository.remoteGroups(names(["a", "b", String(repeating: "z", count: 16_384)])))
        let refs = names(["HEAD", "café", "other"])
        let data = refs.map { Data($0) + Data([31, 97, 0, 10]) }
        XCTAssertTrue(GitRepository.matchesRemoteNames(data, names: refs))
        XCTAssertFalse(GitRepository.matchesRemoteNames(data, names: names(["HEAD", "cafe\u{301}", "other"])))
        XCTAssertFalse(GitRepository.matchesRemoteNames(Array(data.reversed()), names: refs))
        XCTAssertFalse(GitRepository.matchesRemoteNames(Array(data.dropLast()), names: refs))
        XCTAssertFalse(GitRepository.matchesRemoteNames(data + [Data([1])], names: refs))
    }
}

extension WorktreeTests {
    func testDirtyFlagObservationIsPerPathAndSurvivesRefresh() async throws {
        let t = try await TempRepo()
        let store = RepositoryStore(repo: t.repo)
        let first = store.worktreeFlag(for: "one")
        let second = store.worktreeFlag(for: "two")
        withObservationTracking {
            _ = first.dirty
        } onChange: {
            XCTFail("An unrelated worktree must not invalidate the observed row")
        }
        second.dirty = true
        store.invalidateWorktreeChecks()
        XCTAssertTrue(first === store.worktreeFlag(for: "one"))
        XCTAssertEqual(store.worktreeFlag(for: "two").dirty, true)
    }
}

extension WorktreeTests {
    func testDominantRemoteSplitsOnlyAtBoundedDirectoryPrefixes() {
        func groups(_ names: [String]) -> [[String]]? {
            GitRepository.remoteGroups(Array(names.map { "refs/remotes/" + $0 + "\n" }.joined().utf8).split(separator: 10))
        }
        let names = ["fork/main", "origin/HEAD", "origin/a/1", "origin/a/2", "origin/b/1", "origin/b/2",
                     "origin/c/1", "origin/c/2", "upstream/main"]
        XCTAssertEqual(groups(names)?.flatMap { $0 }, ["fork", "origin/HEAD", "origin/a", "origin/b", "origin/c", "upstream"]
            .map { "refs/remotes/" + $0 })
        XCTAssertNil(groups(["fork/main"] + (0..<100).map { "origin/a/t\($0)" }))
        XCTAssertNil(groups(["fork/main"] + (0..<256).flatMap { ["origin/team\($0)/a", "origin/team\($0)/b"] }))
        XCTAssertNil(groups(["fork/main"] + (0..<128).flatMap { i in
            let name = "origin/" + String(repeating: "a", count: 120) + "\(i)/"
            return [name + "a", name + "b"]
        }))
    }

    func testDominantRemoteMatchesGitWithSymbolicHeadAndAmbiguousTag() async throws {
        let t = try await TempRepo()
        _ = try await t.addRemote()
        try await t.g("branch", "origin/main", "HEAD")
        try await t.g("branch", "held", "HEAD")
        try await t.g("tag", "-a", "main", "-m", "annotated")
        try await t.repo.addWorktree(at: t.root.appendingPathComponent("linked").path, source: .existingBranch("held"))
        let input = (0..<12_000).map { "create refs/remotes/origin/team-\($0 % 6)/topic-\($0) HEAD\n" }.joined()
        try await t.git.run(["update-ref", "--stdin"], stdin: input)
        try await t.g("update-ref", "refs/remotes/fork/main", "HEAD")
        try await t.g("update-ref", "refs/remotes/origin/team-0/tag", "refs/tags/main")
        try await t.g("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
        try await t.g("pack-refs", "--all")
        try t.write("a.txt", "two")
        try await t.commitAll("ahead")
        let names = try await t.git.runData(["for-each-ref", "--format=%(refname)", "refs/remotes"])
        XCTAssertEqual(GitRepository.remoteGroups(Array(names).split(separator: 10))?.count, 3)
        for strict in ["true", "false"] {
            try await t.g("config", "core.warnAmbiguousRefs", strict)
            let expected = try await t.repo.refs()
            let actual = try await t.repo.partitionedRefs(splitRemotes: true)
            XCTAssertTrue(actual == expected)
            XCTAssertEqual(actual.first(where: \.isCurrent)?.ahead, 1)
            XCTAssertEqual(actual.filter(\.isCheckedOutElsewhere).count, 1)
        }
    }
}
