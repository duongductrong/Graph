import XCTest
@testable import Graph

final class ReflogTests: XCTestCase {
    private func temporaryRepo() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reflog-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func git(_ args: [String], in dir: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-c", "user.name=Tester", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + args
        p.currentDirectoryURL = dir
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, "git \(args.joined(separator: " ")) failed")
    }

    func testReflogParserClassifiesActionsAndExtractsTimestamps() {
        let s1 = String(repeating: "1", count: 40)
        let s2 = String(repeating: "2", count: 40)
        let s3 = String(repeating: "3", count: 40)
        let raw = [
            "\(s1)\u{1f}HEAD@{1700000300}\u{1f}reset: moving to HEAD~1\u{1f}Alice\u{1f}First commit\u{1f}1700000100",
            "\(s2)\u{1f}HEAD@{1700000200}\u{1f}rebase (finish): returning to refs/heads/main\u{1f}Alice\u{1f}Squashed work\u{1f}1700000150",
            "\(s3)\u{1f}HEAD@{1700000100}\u{1f}commit (amend): Fix typo\u{1f}Bob\u{1f}Fix typo\u{1f}1700000100",
        ].joined(separator: "\u{1e}")

        let entries = ReflogParser.parse(raw, ref: "HEAD")
        XCTAssertEqual(entries.count, 3)

        XCTAssertEqual(entries[0].selector, "HEAD@{0}")
        XCTAssertEqual(entries[0].kind, .reset)
        XCTAssertEqual(entries[0].date, Date(timeIntervalSince1970: 1700000300))

        XCTAssertEqual(entries[1].selector, "HEAD@{1}")
        XCTAssertEqual(entries[1].kind, .rebase)
        XCTAssertEqual(entries[1].date, Date(timeIntervalSince1970: 1700000200))

        XCTAssertEqual(entries[2].selector, "HEAD@{2}")
        XCTAssertEqual(entries[2].kind, .amend)
        XCTAssertEqual(entries[2].commitSubject, "Fix typo")
    }

    func testUndoStackRespectsCapacityAndLIFO() {
        var stack = UndoStack(limit: 2)
        let a1 = UndoableAction.deleteBranch(name: "one", sha: "11111111")
        let a2 = UndoableAction.deleteBranch(name: "two", sha: "22222222")
        let a3 = UndoableAction.dropStash(sha: "33333333", message: "WIP")

        stack.push(a1)
        stack.push(a2)
        stack.push(a3)

        XCTAssertEqual(stack.items.count, 2)
        XCTAssertEqual(stack.latest?.id, a3.id)
        XCTAssertEqual(stack.pop()?.id, a3.id)
        XCTAssertEqual(stack.pop()?.id, a2.id)
        XCTAssertNil(stack.pop())
    }

    func testReflogAndRecoveryOperationsEndToEnd() async throws {
        let dir = try temporaryRepo()
        try git(["init", "-q", "-b", "main"], in: dir)

        let file = dir.appendingPathComponent("note.txt")
        try "v1\n".write(to: file, atomically: true, encoding: .utf8)
        try git(["add", "note.txt"], in: dir)
        try git(["commit", "-q", "-m", "Commit one"], in: dir)

        try "v2\n".write(to: file, atomically: true, encoding: .utf8)
        try git(["add", "note.txt"], in: dir)
        try git(["commit", "-q", "-m", "Commit two"], in: dir)

        let repo = GitRepository(url: dir)
        let tipBeforeReset = try await repo.headSHA()!

        // Create and delete a feature branch, then recover it by SHA.
        try await repo.createBranch("temp-feature", from: tipBeforeReset, checkout: false)
        try await repo.deleteBranch("temp-feature", force: true)
        var branches = try await repo.refs().filter { $0.kind == .localBranch }.map(\.name)
        XCTAssertFalse(branches.contains("temp-feature"))

        try await repo.restoreBranch(name: "temp-feature", at: tipBeforeReset)
        branches = try await repo.refs().filter { $0.kind == .localBranch }.map(\.name)
        XCTAssertTrue(branches.contains("temp-feature"))

        // Create and drop a stash, then recover it by SHA.
        try "v2-dirty\n".write(to: file, atomically: true, encoding: .utf8)
        try await repo.stashPush(message: "Important WIP", includeUntracked: true)
        let stashesBefore = try await repo.stashes()
        XCTAssertEqual(stashesBefore.count, 1)
        let dropped = stashesBefore[0]
        try await repo.stashDrop(dropped.ref)
        let stashesAfterDrop = try await repo.stashes()
        XCTAssertTrue(stashesAfterDrop.isEmpty)

        try await repo.restoreDroppedStash(sha: dropped.sha, message: dropped.message)
        let stashesRestored = try await repo.stashes()
        XCTAssertEqual(stashesRestored.count, 1)
        XCTAssertEqual(stashesRestored[0].sha, dropped.sha)

        // Reset hard and verify reflog records both the reset and the previous commit.
        try await repo.reset(to: "HEAD~1", mode: "--hard")
        let entries = try await repo.reflog(ref: "HEAD", limit: 10)
        XCTAssertGreaterThanOrEqual(entries.count, 2)
        XCTAssertEqual(entries[0].kind, .reset)
        XCTAssertTrue(entries.contains { $0.sha == tipBeforeReset })
    }

    func testEntryIDsSurviveNewerEntriesAndSeparateIdenticalRecords() {
        func record(_ sha: Character, _ time: Int, _ action: String) -> String {
            "\(String(repeating: sha, count: 40))\u{1f}HEAD@{\(time)}\u{1f}\(action)\u{1f}Alice\u{1f}Subject\u{1f}\(time)"
        }
        let older = [record("1", 200, "reset: moving to HEAD"), record("1", 200, "reset: moving to HEAD"),
                     record("2", 100, "commit: two")]
        let before = ReflogParser.parse(older.joined(separator: "\u{1e}"))
        XCTAssertEqual(Set(before.map(\.id)).count, 3)

        let newer = [record("3", 300, "commit: three"), record("1", 200, "reset: moving to HEAD")] + older
        let after = ReflogParser.parse(newer.joined(separator: "\u{1e}"))
        XCTAssertEqual(Set(after.map(\.id)).count, 5)
        XCTAssertEqual(after.suffix(3).map(\.id), before.map(\.id))
        XCTAssertEqual(after.last?.selector, "HEAD@{4}")
    }

    func testUnreachableCommitsAreThoseNoRefCanReach() async throws {
        let r = try await TempRepo()
        func head() async throws -> String {
            try await r.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let first = try await head()
        try r.write("a.txt", "two\n")
        try await r.commitAll("two")
        let kept = try await head()
        try r.write("a.txt", "three\n")
        try await r.commitAll("three")
        let lost = try await head()
        try await r.g("reset", "-q", "--hard", "HEAD~1")

        let missing = String(repeating: "d", count: 40)
        let dangling = try await r.repo.unreachableCommits(among: [first, kept, lost, lost, missing])
        XCTAssertEqual(dangling, [lost])
        let none = try await r.repo.unreachableCommits(among: [])
        XCTAssertTrue(none.isEmpty)

        // A tag is enough to keep it.
        try await r.g("tag", "keep", lost)
        let tagged = try await r.repo.unreachableCommits(among: [lost])
        XCTAssertTrue(tagged.isEmpty)
    }

    @MainActor
    func testListCacheOnlyRebuildsWhenItsInputsChange() {
        let raw = ["commit: alpha", "reset: moving to HEAD~1"].enumerated().map { i, action in
            "\(String(repeating: "\(i + 1)", count: 40))\u{1f}HEAD@{\(200 - i)}\u{1f}\(action)\u{1f}Alice\u{1f}Subject\u{1f}1"
        }.joined(separator: "\u{1e}")
        let entries = ReflogParser.parse(raw)
        let cache = ReflogListCache()
        XCTAssertEqual(cache.rows(of: entries, kind: nil, query: "").count, 2)
        let version = cache.version
        _ = cache.rows(of: entries, kind: nil, query: "  ")
        XCTAssertEqual(cache.version, version)
        XCTAssertEqual(cache.rows(of: entries, kind: nil, query: "ALPHA").map(\.action), ["commit: alpha"])
        XCTAssertEqual(cache.rows(of: entries, kind: .reset, query: "").map(\.kind), [.reset])
        XCTAssertTrue(cache.rows(of: entries, kind: .reset, query: "alpha").isEmpty)
        XCTAssertEqual(cache.rows(of: Array(entries.prefix(1)), kind: nil, query: "").count, 1)
    }

    @MainActor
    func testRepositoryStoreUndoGuardsHardResetRestoreAndTagUndo() async throws {
        let r = try await TempRepo()
        defer { _ = r }
        let c1 = try await r.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        try r.write("feature.txt", "hello\n")
        try await r.commitAll("second commit")
        let c2 = try await r.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)

        let store = RepositoryStore(repo: r.repo)
        await store.reload()

        // 1. Hard reset to c1, then undo: working tree and HEAD must both return cleanly to c2.
        await store.reset(to: c1, mode: "--hard")
        XCTAssertEqual(store.headSHA, c1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: r.dir.appendingPathComponent("feature.txt").path))
        await store.undoLatestAction()
        XCTAssertEqual(store.headSHA, c2)
        XCTAssertTrue(store.status.isClean, "Undoing a hard reset must restore the working tree cleanly")
        XCTAssertTrue(FileManager.default.fileExists(atPath: r.dir.appendingPathComponent("feature.txt").path))

        // 2. Reset to c1, then make a new commit c3: undoing the stale reset must refuse and keep c3 intact.
        await store.reset(to: c1, mode: "--hard")
        let staleReset = try XCTUnwrap(store.undoStack.latest)
        try r.write("after.txt", "new work\n")
        try await r.commitAll("third commit")
        let c3 = try await r.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        await store.reload()

        await store.undo(staleReset)
        XCTAssertEqual(store.headSHA, c3, "Undo must refuse when HEAD moved after the recorded reset")
        XCTAssertEqual(store.toast?.kind, .error)

        // 3. Deleting a local tag records Undo and restores the tag at its target SHA.
        try await r.repo.createTag("v1.2.3", at: c2)
        await store.reload()
        let tagRef = try XCTUnwrap(store.refs.first { $0.kind == .tag && $0.name == "v1.2.3" })
        await store.deleteTag(tagRef, alsoRemote: false)
        XCTAssertFalse(store.refs.contains { $0.kind == .tag && $0.name == "v1.2.3" })

        await store.undoLatestAction()
        let restoredTag = try XCTUnwrap(store.refs.first { $0.kind == .tag && $0.name == "v1.2.3" })
        XCTAssertEqual(restoredTag.target, c2)
    }
}
