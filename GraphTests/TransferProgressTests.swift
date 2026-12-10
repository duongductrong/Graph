import XCTest
@testable import Graph

/// Collects events from git's reader threads.
private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [RemoteOpEvent] = []
    var events: [RemoteOpEvent] { lock.withLock { storage } }
    var handler: RemoteOpHandler { { [self] e in lock.withLock { storage.append(e) } } }
    var logLines: [String] { events.compactMap { if case .log(let l) = $0 { l } else { nil } } }
    var progress: [TransferProgress] { events.compactMap { if case .progress(let p) = $0 { p } else { nil } } }
}

final class TransferProgressTests: XCTestCase {

    private func pushFromOtherClone(_ t: TempRepo) async throws {
        let other = try await t.clone(named: "other")
        try other.write("b.txt", "b\n")
        try await other.git.run(["add", "-A"])
        try await other.git.run(["commit", "-q", "-m", "b"])
        try await other.git.run(["push", "-q"])
    }

    // MARK: Parsing

    func testParsesPushOutputWithCountsAndThroughput() {
        let p = TransferProgress.parse(line: "Writing objects: 100% (32/32), 5.73 MiB | 17.09 MiB/s, done.")
        XCTAssertEqual(p?.phase, "Writing objects")
        XCTAssertEqual(p?.fraction, 1)
        XCTAssertEqual(p?.current, 32)
        XCTAssertEqual(p?.total, 32)
        XCTAssertEqual(p?.throughput, "17.09 MiB/s")

        let counting = TransferProgress.parse(line: "Counting objects:   3% (1/32)")
        XCTAssertEqual(counting?.fraction ?? 0, 0.03, accuracy: 0.0001)
        XCTAssertNil(counting?.throughput)
    }

    func testParsesFetchAndRemotePrefixedLines() {
        XCTAssertEqual(TransferProgress.parse(line: "Receiving objects:  45% (9/20), 1.00 MiB | 2.50 MiB/s")?.throughput, "2.50 MiB/s")
        XCTAssertEqual(TransferProgress.parse(line: "Resolving deltas: 100% (4/4), done.")?.phase, "Resolving deltas")
        let remote = TransferProgress.parse(line: "remote: Compressing objects:  50% (2/4)")
        XCTAssertEqual(remote?.phase, "Compressing objects")
        XCTAssertEqual(remote?.total, 4)
        // Count-only lines carry no percentage.
        let enumerating = TransferProgress.parse(line: "remote: Enumerating objects: 32, done.")
        XCTAssertEqual(enumerating?.current, 32)
        XCTAssertNil(enumerating?.fraction)
    }

    func testIgnoresLinesThatAreNotProgress() {
        for line in ["From github.com:o/r", " * branch            main       -> FETCH_HEAD", "Fetching origin",
                     "fatal: Could not read from remote repository.", "To /tmp/remote.git", "Updating 1a2b..3c4d"] {
            XCTAssertNil(TransferProgress.parse(line: line), line)
        }
    }

    func testRemovingKeepsOnlyTheFailure() {
        let stderr = "Enumerating objects: 5, done.\nCounting objects:  40% (2/5)\rCounting objects: 100% (5/5), done.\n"
            + "remote: Compressing objects: 100% (3/3), done.\n ! [rejected]        main -> main (fetch first)\n"
            + "error: failed to push some refs to '/tmp/r.git'\n"
        let cleaned = TransferProgress.removing(from: stderr)
        XCTAssertFalse(cleaned.contains("objects"))
        XCTAssertTrue(cleaned.contains("[rejected]"))
        XCTAssertEqual(GitError(command: "push", status: 1, stderr: cleaned).failure, .nonFastForward)
    }

    // MARK: Line assembly

    func testAssemblerJoinsLinesSplitAcrossChunksAndCarriageReturns() {
        var a = LineAssembler()
        XCTAssertEqual(a.feed("Receiving obj"), [])
        XCTAssertEqual(a.feed("ects:  10% (1/10)\rReceiving objects:  50%"), ["Receiving objects:  10% (1/10)"])
        XCTAssertEqual(a.feed(" (5/10)\r\nFrom x\n"), ["Receiving objects:  50% (5/10)", "From x"])
        XCTAssertEqual(a.feed("tail"), [])
        XCTAssertEqual(a.flush(), "tail")
        XCTAssertNil(a.flush())
    }

    func testParserReportsRemoteFromStdoutAndLogsFinalLines() {
        let log = EventLog()
        let parser = RemoteOutputParser(handler: log.handler)
        parser.stdout("Fetching origin\n")
        parser.stderr("Receiving objects:  50% (1/2)\rReceiving objects: 100% (2/2), done.\n")
        parser.stdout("Fetching upstream\n")
        parser.finish()

        XCTAssertEqual(log.events.first, .remote("origin"))
        XCTAssertEqual(log.progress.map(\.remote), ["origin", "origin"])
        XCTAssertTrue(log.events.contains(.remote("upstream")))
        // Intermediate redraws stay out of the log; the final line of the phase is kept.
        XCTAssertEqual(log.logLines, ["Fetching origin", "Receiving objects: 100% (2/2), done.", "Fetching upstream"])
    }

    func testCredentialsNeverReachTheHandler() {
        let log = EventLog()
        let parser = RemoteOutputParser(handler: log.handler)
        parser.stderr("fatal: unable to access 'https://user:ghp_secret123@github.com/o/r.git/': 403\n")
        parser.stdout("From https://user:ghp_sec")   // split mid-URL
        parser.stdout("ret123@github.com/o/r\n")
        parser.finish()
        XCTAssertEqual(log.logLines.count, 2)
        for line in log.logLines { XCTAssertFalse(line.contains("ghp_secret123"), line) }
    }

    func testPullTransferEndIsRecognised() {
        XCTAssertFalse(RemoteOperation.pullLeftTransfer("Receiving objects: 100% (2/2), done."))
        XCTAssertFalse(RemoteOperation.pullLeftTransfer("remote: Counting objects: 3, done."))
        for line in ["From /tmp/r", "   1a2b..3c4d  main       -> origin/main", "Updating 1a2b..3c4d",
                     "Already up to date.", "Successfully rebased and updated refs/heads/main."] {
            XCTAssertTrue(RemoteOperation.pullLeftTransfer(line), line)
        }
    }

    /// `pull --progress` passes `--progress` on to the merge, whose checkout reports `Updating files`.
    @MainActor
    func testPullCancelIsRefusedOnceCheckoutProgressAppears() throws {
        let op = RemoteOperation(action: .pull, label: "Pulling…")
        op.handler(.progress(try XCTUnwrap(TransferProgress.parse(line: "Receiving objects:  45% (9/20)"))))
        XCTAssertFalse(op.buffer.hasLeftTransfer)
        op.handler(.progress(try XCTUnwrap(TransferProgress.parse(line: "Updating files:  45% (9/20)"))))
        XCTAssertTrue(op.buffer.hasLeftTransfer)
        op.cancel()
        XCTAssertFalse(op.cancelledByUser)
        XCTAssertFalse(op.canCancel)
    }

    /// Objects an auto-fetch already brought in: the pull's fetch prints nothing, then merges. `FETCH_HEAD`
    /// is the only sign.
    @MainActor
    func testPullCancelIsRefusedAfterASilentFetch() async throws {
        let t = try await TempRepo()
        _ = try await t.addRemote()
        try await pushFromOtherClone(t)
        let fetchHead = await t.repo.gitPath("FETCH_HEAD")
        XCTAssertEqual(fetchHead?.lastPathComponent, "FETCH_HEAD")

        let early = RemoteOperation(action: .pull, label: "Pulling…")
        early.fetchHead = fetchHead
        early.cancel()
        XCTAssertTrue(early.cancelledByUser, "nothing fetched yet: Cancel must work")

        let late = RemoteOperation(action: .pull, label: "Pulling…")
        late.fetchHead = fetchHead
        try await Task.sleep(for: .milliseconds(20))
        try await t.g("fetch", "-q")
        late.cancel()
        XCTAssertFalse(late.cancelledByUser)
        XCTAssertFalse(late.canCancel)
    }

    // MARK: Real git

    func testPushAndFetchStreamProgress() async throws {
        let t = try await TempRepo()
        _ = try await t.addRemote()
        try t.write("big.bin", String(repeating: UUID().uuidString, count: 20_000))
        try await t.commitAll("big")

        let pushLog = EventLog()
        try await t.repo.push(progress: pushLog.handler)
        XCTAssertTrue(pushLog.progress.contains { $0.phase == "Writing objects" }, "\(pushLog.events)")

        try await pushFromOtherClone(t)

        let fetchLog = EventLog()
        try await t.repo.fetch(progress: fetchLog.handler)
        XCTAssertTrue(fetchLog.logLines.contains { $0.contains("origin/main") }, "\(fetchLog.events)")
    }

    func testFailedPushKeepsItsClassificationWithProgress() async throws {
        let t = try await TempRepo()
        _ = try await t.addRemote()
        try await pushFromOtherClone(t)
        try t.write("c.txt", "c\n")
        try await t.commitAll("c")

        do {
            try await t.repo.push(progress: EventLog().handler)
            XCTFail("expected rejection")
        } catch let e as GitError {
            XCTAssertEqual(e.failure, .nonFastForward, e.stderr)
            XCTAssertFalse(e.stderr.contains("objects:"), e.stderr)
        }
    }

    /// A remote that never answers: Cancel must stop git and its transport at once and leave no locks.
    func testCancelledFetchStopsPromptlyAndLeavesNoLocks() async throws {
        let t = try await TempRepo()
        _ = try await t.addRemote()
        try await t.g("config", "remote.origin.uploadpack", "sh -c 'sleep 30' x")

        let startedAt = Date()
        let repo = t.repo
        let task = Task { try await repo.fetch(progress: EventLog().handler) }
        try await Task.sleep(for: .seconds(1))
        task.cancel()
        do { try await task.value; XCTFail("expected cancellation") } catch is CancellationError {}
        XCTAssertLessThan(Date().timeIntervalSince(startedAt), 8)
        let locks = await repo.remoteOperationLocks(since: startedAt)
        XCTAssertEqual(locks, [])
    }

    @MainActor
    func testStoreReportsUserCancelAndIgnoresASecondRequest() async throws {
        let t = try await TempRepo()
        _ = try await t.addRemote()
        try await t.g("config", "remote.origin.uploadpack", "sh -c 'sleep 30' x")
        let store = RepositoryStore(repo: t.repo)
        await store.reload()

        let first = Task { await store.fetch() }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNotNil(store.remoteOperations[.fetch])
        let ignored = await store.performRemote(.fetch, "Fetching…") { _, _ in XCTFail("second fetch ran") }
        XCTAssertFalse(ignored)

        store.cancelRemoteOperation(.fetch)
        await first.value
        XCTAssertNil(store.remoteOperations[.fetch])
        XCTAssertFalse(store.isRunning(.fetch))
        XCTAssertEqual(store.toast?.kind, .info)
        XCTAssertEqual(store.toast?.message, "Fetch cancelled")
        XCTAssertEqual(store.toast?.actions, [.showLog])
        XCTAssertTrue(store.lastRemoteLog?.lines.contains("Cancelled by user.") == true)
    }
}
