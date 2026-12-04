import XCTest
@testable import Graph

final class RepositoryWatcherTests: XCTestCase {
    func testWatchedRootsDeduplicatesNestedGitDir() {
        let roots = RepositoryWatcher.watchedRoots(
            workingTree: "/tmp/repo/",
            gitDir: "/tmp/repo/.git",
            commonDir: "/tmp/repo/.git"
        )
        XCTAssertEqual(roots, ["/tmp/repo"])
    }

    func testWatchedRootsIncludesExternalWorktreeGitDirs() {
        let roots = RepositoryWatcher.watchedRoots(
            workingTree: "/tmp/wt-feature",
            gitDir: "/tmp/main/.git/worktrees/wt-feature",
            commonDir: "/tmp/main/.git"
        )
        // commonDir is an ancestor of gitDir, so watching workingTree + commonDir covers both.
        XCTAssertEqual(roots, ["/tmp/wt-feature", "/tmp/main/.git"])
    }

    func testClassifyWorkingTreeFile() {
        let scope = RepositoryWatcher.classify(
            paths: ["/tmp/repo/Sources/App.swift"],
            workingTree: "/tmp/repo",
            gitDir: "/tmp/repo/.git",
            commonDir: "/tmp/repo/.git"
        )
        XCTAssertEqual(scope, .workingTree)
    }

    func testClassifyIgnoresLockFilesAndDSStore() {
        let scope = RepositoryWatcher.classify(
            paths: [
                "/tmp/repo/.DS_Store",
                "/tmp/repo/.git/index.lock",
                "/tmp/repo/.git/objects/ab/cdef1234",
                "/tmp/repo/.git/COMMIT_EDITMSG",
            ],
            workingTree: "/tmp/repo",
            gitDir: "/tmp/repo/.git",
            commonDir: "/tmp/repo/.git"
        )
        XCTAssertNil(scope)
    }

    func testClassifyGitIndexIsWorkingTree() {
        let scope = RepositoryWatcher.classify(
            paths: ["/tmp/repo/.git/index"],
            workingTree: "/tmp/repo",
            gitDir: "/tmp/repo/.git",
            commonDir: "/tmp/repo/.git"
        )
        XCTAssertEqual(scope, .workingTree)
    }

    func testClassifyRefsAndHeadUpgradeToFull() {
        let scope = RepositoryWatcher.classify(
            paths: [
                "/tmp/repo/README.md",
                "/tmp/repo/.git/refs/heads/main",
            ],
            workingTree: "/tmp/repo",
            gitDir: "/tmp/repo/.git",
            commonDir: "/tmp/repo/.git"
        )
        XCTAssertEqual(scope, .full)
    }

    func testClassifyWorktreeCommonDirRefsTriggersFull() {
        let scope = RepositoryWatcher.classify(
            paths: ["/tmp/main/.git/refs/heads/other-branch"],
            workingTree: "/tmp/wt-feature",
            gitDir: "/tmp/main/.git/worktrees/wt-feature",
            commonDir: "/tmp/main/.git"
        )
        XCTAssertEqual(scope, .full)
    }

    func testLiveFSEventsDetectsFileWriteAndStopsCleanly() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("graph-watcher-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let repo = try await GitRepository.create(at: dir, createReadme: true)
        let dirs = try await repo.gitDirectories()
        let canonicalRoot = URL(fileURLWithPath: GitRepository.canonicalPath(dir.path))

        let exp = expectation(description: "Watcher fires on file write")
        exp.assertForOverFulfill = false
        var receivedScopes: [RepositoryWatcher.ChangeScope] = []
        let lock = NSLock()
        let watcher = RepositoryWatcher(
            workingTree: canonicalRoot,
            gitDir: dirs.gitDir,
            commonDir: dirs.commonDir,
            debounce: 0.1
        ) { scope in
            lock.lock()
            receivedScopes.append(scope)
            lock.unlock()
            exp.fulfill()
        }
        watcher.start()
        defer { watcher.stop() }

        // Give FSEvents a brief moment to register before modifying a file.
        try await Task.sleep(for: .milliseconds(250))
        try "hello watcher\n".write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

        await fulfillment(of: [exp], timeout: 5.0)
        watcher.stop()
        lock.lock()
        let scopes = receivedScopes
        lock.unlock()
        XCTAssertFalse(scopes.isEmpty)
    }

    func testWatcherDeallocatesWithoutRetainCycle() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("graph-watcher-leak-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        weak var weakWatcher: RepositoryWatcher?
        do {
            let watcher = RepositoryWatcher(
                workingTree: dir,
                gitDir: dir.appendingPathComponent(".git"),
                commonDir: dir.appendingPathComponent(".git"),
                debounce: 0.1
            ) { _ in }
            weakWatcher = watcher
            watcher.start()
            watcher.stop()
        }
        XCTAssertNil(weakWatcher, "RepositoryWatcher must not leak its FSEventStream context or retain itself")
    }
}
