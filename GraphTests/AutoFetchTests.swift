import XCTest
@testable import Graph

final class AutoFetchTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "com.trongduong.graph.tests.autofetch.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func temporaryFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("autofetch-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func git(_ args: [String], in dir: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + args
        p.currentDirectoryURL = dir
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, args.joined(separator: " "))
    }

    func testSettingsDefaultsAndPersistence() {
        XCTAssertEqual(AutoFetchSettings.interval(defaults), .fifteenMinutes)
        XCTAssertTrue(NotificationSettings.isEnabled(defaults))
        XCTAssertTrue(NotificationSettings.notifiesNewCommits(defaults))
        XCTAssertTrue(NotificationSettings.notifiesLongOps(defaults))

        defaults.set(AutoFetchInterval.off.rawValue, forKey: AutoFetchSettings.intervalKey)
        XCTAssertEqual(AutoFetchSettings.interval(defaults), .off)
        XCTAssertNil(AutoFetchSettings.interval(defaults).seconds)

        defaults.set(false, forKey: NotificationSettings.enabledKey)
        XCTAssertFalse(NotificationSettings.notifiesNewCommits(defaults))
        XCTAssertFalse(NotificationSettings.notifiesLongOps(defaults))
    }

    func testAutoFetchTrackerDetectsAndDeduplicatesNewUpstreamCommits() {
        var tracker = AutoFetchTracker()

        let beforeStatus = WorkingTreeStatus(branch: "main", upstream: "origin/main", ahead: 0, behind: 0)
        let afterStatus = WorkingTreeStatus(branch: "main", upstream: "origin/main", ahead: 0, behind: 2)
        let beforeRefs = [GitRef(fullName: "refs/remotes/origin/main", name: "origin/main", kind: .remoteBranch, target: "aaa")]
        let afterRefs = [GitRef(fullName: "refs/remotes/origin/main", name: "origin/main", kind: .remoteBranch, target: "bbb")]

        let first = tracker.evaluate(
            repoPath: "/tmp/repo",
            repoName: "Graph",
            beforeStatus: beforeStatus,
            afterStatus: afterStatus,
            beforeRefs: beforeRefs,
            afterRefs: afterRefs
        )
        XCTAssertNotNil(first)
        XCTAssertEqual(first?.newCommitCount, 2)
        XCTAssertEqual(first?.totalBehind, 2)
        XCTAssertEqual(first?.title, "Graph · main")
        XCTAssertEqual(first?.body, "2 new commits on origin/main")

        // Same upstream SHA on a later fetch produces no duplicate notification.
        let duplicate = tracker.evaluate(
            repoPath: "/tmp/repo",
            repoName: "Graph",
            beforeStatus: beforeStatus,
            afterStatus: afterStatus,
            beforeRefs: beforeRefs,
            afterRefs: afterRefs
        )
        XCTAssertNil(duplicate)

        // Another upstream commit arrives: reports delta 1 and total behind 3.
        let afterStatus2 = WorkingTreeStatus(branch: "main", upstream: "origin/main", ahead: 0, behind: 3)
        let afterRefs2 = [GitRef(fullName: "refs/remotes/origin/main", name: "origin/main", kind: .remoteBranch, target: "ccc")]
        let second = tracker.evaluate(
            repoPath: "/tmp/repo",
            repoName: "Graph",
            beforeStatus: afterStatus,
            afterStatus: afterStatus2,
            beforeRefs: afterRefs,
            afterRefs: afterRefs2
        )
        XCTAssertEqual(second?.newCommitCount, 1)
        XCTAssertEqual(second?.totalBehind, 3)
        XCTAssertEqual(second?.body, "1 new commit on origin/main (3 behind total)")
    }

    func testSilentFetchDetectsUpstreamCommitsAndDirtyScannerReportsBehind() async throws {
        let root = try temporaryFolder()
        let server = root.appendingPathComponent("server")
        let client = root.appendingPathComponent("client")

        try git(["init", "-q", "-b", "main", "server"], in: root)
        try git(["commit", "-q", "--allow-empty", "-m", "initial"], in: server)
        try git(["clone", "-q", "server", "client"], in: root)

        let repo = GitRepository(url: client)
        let beforeStatus = try await repo.status()
        let beforeRefs = try await repo.refs()
        XCTAssertEqual(beforeStatus.behind, 0)

        // Advance server by two commits.
        try git(["commit", "-q", "--allow-empty", "-m", "remote 1"], in: server)
        try git(["commit", "-q", "--allow-empty", "-m", "remote 2"], in: server)

        try await repo.fetchSilent(prune: true)
        let afterStatus = try await repo.status()
        let afterRefs = try await repo.refs()
        XCTAssertEqual(afterStatus.behind, 2)

        var tracker = AutoFetchTracker()
        let update = tracker.evaluate(
            repoPath: client.path,
            repoName: "client",
            beforeStatus: beforeStatus,
            afterStatus: afterStatus,
            beforeRefs: beforeRefs,
            afterRefs: afterRefs
        )
        XCTAssertEqual(update?.newCommitCount, 2)
        XCTAssertEqual(update?.upstream, "origin/main")

        // Verify DirtyRepoScanner also surfaces ahead/behind counts.
        let summary = await DirtyRepoScanner.probe(url: client)
        XCTAssertEqual(summary?.behind, 2)
        XCTAssertEqual(summary?.ahead, 0)
    }
}
