import XCTest
@testable import Graph

@MainActor
final class SubmoduleTests: XCTestCase {
    private let allowFileProtocolEnv = [
        "GIT_CONFIG_COUNT": "1",
        "GIT_CONFIG_KEY_0": "protocol.file.allow",
        "GIT_CONFIG_VALUE_0": "always",
    ]

    // MARK: - Pure Parser Unit Tests

    func testParsesGitmodulesConfigWithCustomNamesAndDots() {
        let records = [
            "submodule.vendor/lib.v2.path\nvendor/lib v2",
            "submodule.vendor/lib.v2.url\nhttps://github.com/org/lib-v2.git",
            "submodule.vendor/lib.v2.branch\nmain",
            "submodule.core.path\ncore",
            "submodule.core.url\ngit@github.com:org/core.git",
        ]
        let raw = records.joined(separator: "\0") + "\0"

        let parsed = GitRepository.parseGitmodulesConfig(raw)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].name, "vendor/lib.v2")
        XCTAssertEqual(parsed[0].path, "vendor/lib v2")
        XCTAssertEqual(parsed[0].url, "https://github.com/org/lib-v2.git")
        XCTAssertEqual(parsed[0].branch, "main")

        XCTAssertEqual(parsed[1].name, "core")
        XCTAssertEqual(parsed[1].path, "core")
        XCTAssertEqual(parsed[1].url, "git@github.com:org/core.git")
        XCTAssertNil(parsed[1].branch)
    }

    func testParsesSubmoduleStatusLines() {
        let out = """
         1111111111111111111111111111111111111111 libs/alpha (v1.2.0)
        -2222222222222222222222222222222222222222 libs/uninit path
        +3333333333333333333333333333333333333333 vendor/beta (heads/main)
        U4444444444444444444444444444444444444444 vendor/conflict
        """

        let entries = GitRepository.parseSubmoduleStatus(out)
        XCTAssertEqual(entries.count, 4)

        XCTAssertEqual(entries[0].state, .clean)
        XCTAssertEqual(entries[0].path, "libs/alpha")
        XCTAssertEqual(entries[0].describe, "v1.2.0")

        XCTAssertEqual(entries[1].state, .uninitialized)
        XCTAssertEqual(entries[1].path, "libs/uninit path")
        XCTAssertNil(entries[1].describe)

        XCTAssertEqual(entries[2].state, .commitChanged)
        XCTAssertEqual(entries[2].path, "vendor/beta")
        XCTAssertEqual(entries[2].describe, "heads/main")

        XCTAssertEqual(entries[3].state, .conflicted)
        XCTAssertEqual(entries[3].path, "vendor/conflict")
        XCTAssertNil(entries[3].describe)
    }

    func testParsesPorcelainV2SubmoduleFlags() {
        let out = [
            "# branch.head main",
            "1 .M SC.. 160000 160000 160000 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb libs/alpha",
            "1 .M S.MU 160000 160000 160000 cccccccccccccccccccccccccccccccccccccccc cccccccccccccccccccccccccccccccccccccccc libs/dirty",
            "1 M. N... 100644 100644 100644 dddddddddddddddddddddddddddddddddddddddd eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee README.md",
            "",
        ].joined(separator: "\0")

        let status = GitRepository.parseStatus(out)
        XCTAssertEqual(status.staged.count, 1)
        XCTAssertFalse(status.staged[0].isSubmodule)

        XCTAssertEqual(status.unstaged.count, 2)
        XCTAssertTrue(status.unstaged[0].isSubmodule)
        XCTAssertEqual(status.unstaged[0].submoduleState, SubmoduleChangeState(commitChanged: true, hasModifiedContent: false, hasUntrackedContent: false))

        XCTAssertTrue(status.unstaged[1].isSubmodule)
        XCTAssertEqual(status.unstaged[1].submoduleState, SubmoduleChangeState(commitChanged: false, hasModifiedContent: true, hasUntrackedContent: true))
        XCTAssertEqual(status.unstaged[1].submoduleState?.isDirty, true)
    }

    // MARK: - Integration Tests (Real Git CLI)

    func testAddStatusDiffEditDeinitAndRemoveSubmodule() async throws {
        // Create a child repository and publish it to a bare remote.
        let child = try await TempRepo(initialFiles: ["lib.swift": "let version = 1\n"])
        _ = try await child.addRemote(push: true)
        let childRemotePath = child.root.appendingPathComponent("remote.git").path

        // Create parent repository and allow local file protocol for this test repo.
        let parent = try await TempRepo(initialFiles: ["README.md": "# Parent\n"])
        try await parent.g("config", "protocol.file.allow", "always")

        // Fast-path: no `.gitmodules` yet.
        let initial = try await parent.repo.submodules()
        XCTAssertTrue(initial.isEmpty)

        // 1. Add submodule.
        try await parent.repo.addSubmodule(
            url: childRemotePath,
            path: "vendor/lib",
            branch: "main",
            environment: allowFileProtocolEnv
        )
        try await parent.commitAll("Add vendor/lib submodule")

        var subs = try await parent.repo.submodules()
        XCTAssertEqual(subs.count, 1)
        XCTAssertEqual(subs[0].path, "vendor/lib")
        XCTAssertEqual(subs[0].url, childRemotePath)
        XCTAssertEqual(subs[0].branch, "main")
        XCTAssertEqual(subs[0].state, .clean)
        XCTAssertTrue(subs[0].isDirect)

        // 2. Make a new commit inside the submodule working copy and verify status + DiffLoader.
        let subDir = parent.dir.appendingPathComponent("vendor/lib")
        let subGit = GitRunner(workingDirectory: subDir)
        try await subGit.run(["config", "user.name", "Tester"])
        try await subGit.run(["config", "user.email", "tester@example.com"])
        try await subGit.run(["config", "commit.gpgsign", "false"])
        try "let version = 2\n".write(to: subDir.appendingPathComponent("lib.swift"), atomically: true, encoding: .utf8)
        try await subGit.run(["add", "-A"])
        try await subGit.run(["commit", "-q", "-m", "Bump version to 2"])

        let st = try await parent.repo.status()
        let change = try XCTUnwrap(st.unstaged.first { $0.path == "vendor/lib" })
        XCTAssertTrue(change.isSubmodule)
        XCTAssertEqual(change.submoduleState?.commitChanged, true)

        subs = try await parent.repo.submodules()
        XCTAssertEqual(subs[0].state, .commitChanged)

        // Verify DiffLoader produces `.submodule(SubmoduleDiffPayload)` instead of `.notFound`.
        let (sideA, sideB) = await DiffLoader.sides(for: .workingTree(path: "vendor/lib"), repo: parent.repo)
        let loaded = await DiffLoader.load(repo: parent.repo, a: sideA, b: sideB, ignoreWhitespace: false)
        guard case .submodule(let payload) = loaded else {
            XCTFail("Expected .submodule diff result, got \(loaded)")
            return
        }
        XCTAssertEqual(payload.path, "vendor/lib")
        XCTAssertEqual(payload.direction, .fastForward)
        XCTAssertEqual(payload.commits.count, 1)
        XCTAssertEqual(payload.commits[0].subject, "Bump version to 2")
        XCTAssertNotNil(payload.oldSHA)
        XCTAssertNotNil(payload.newSHA)
        XCTAssertNotEqual(payload.oldSHA, payload.newSHA)

        // Discard submodule pointer change reverts submodule HEAD cleanly.
        try await parent.repo.discard([change])
        let afterDiscard = try await parent.repo.submodules()
        XCTAssertEqual(afterDiscard[0].state, .clean)

        // 3. Edit branch & URL + sync.
        try await parent.repo.setSubmoduleBranch(path: "vendor/lib", branch: nil)
        subs = try await parent.repo.submodules()
        XCTAssertNil(subs[0].branch)

        let updatedURL = childRemotePath + "/"
        try await parent.repo.setSubmoduleURL(path: "vendor/lib", url: updatedURL, sync: true)
        subs = try await parent.repo.submodules()
        XCTAssertEqual(subs[0].url, updatedURL)
        try await parent.commitAll("Update submodule URL and branch")

        // 4. Deinit leaves `.gitmodules` entry as uninitialized.
        try await parent.repo.deinitSubmodule(path: "vendor/lib", force: false)
        subs = try await parent.repo.submodules()
        XCTAssertEqual(subs.count, 1)
        XCTAssertEqual(subs[0].state, .uninitialized)

        // Re-initialize via updateSubmodules.
        try await parent.repo.updateSubmodules(paths: ["vendor/lib"], initSubmodules: true, recursive: true)
        subs = try await parent.repo.submodules()
        XCTAssertEqual(subs[0].state, .clean)

        // 5. Remove permanently cleans `.gitmodules`, working tree, and `.git/modules/<name>`.
        try await parent.repo.removeSubmodule(subs[0], force: false)
        subs = try await parent.repo.submodules()
        XCTAssertTrue(subs.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: subDir.path))
        let moduleGitDir = parent.dir.appendingPathComponent(".git/modules/vendor/lib")
        XCTAssertFalse(FileManager.default.fileExists(atPath: moduleGitDir.path))
    }

    func testCloneWithRecurseSubmodulesInitializesSubmodule() async throws {
        let child = try await TempRepo(initialFiles: ["c.txt": "child\n"])
        _ = try await child.addRemote(push: true)
        let childRemotePath = child.root.appendingPathComponent("remote.git").path

        let parent = try await TempRepo(initialFiles: ["p.txt": "parent\n"])
        try await parent.g("config", "protocol.file.allow", "always")
        try await parent.repo.addSubmodule(url: childRemotePath, path: "deps/child", environment: allowFileProtocolEnv)
        try await parent.commitAll("Add child")
        _ = try await parent.addRemote(push: true)
        let parentRemotePath = parent.root.appendingPathComponent("remote.git").path

        let dest = parent.root.appendingPathComponent("cloned-recursive")
        let cloned = try await GitRepository.clone(
            remoteURL: parentRemotePath,
            to: dest,
            recurseSubmodules: true,
            environment: allowFileProtocolEnv
        )
        let subs = try await cloned.submodules()
        XCTAssertEqual(subs.count, 1)
        XCTAssertEqual(subs[0].path, "deps/child")
        XCTAssertEqual(subs[0].state, .clean)
    }

    func testStoreOpensSubmoduleTabAndClosesItOnRemoval() async throws {
        let child = try await TempRepo(initialFiles: ["c.txt": "child\n"])
        _ = try await child.addRemote(push: true)
        let childRemotePath = child.root.appendingPathComponent("remote.git").path

        let parent = try await TempRepo(initialFiles: ["p.txt": "parent\n"])
        try await parent.g("config", "protocol.file.allow", "always")
        try await parent.repo.addSubmodule(url: childRemotePath, path: "deps/child", environment: allowFileProtocolEnv)
        try await parent.commitAll("Add child")

        let suite = "graph-submodule-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = WorkspaceStore(defaults: defaults)
        let store = RepositoryStore(repo: parent.repo)
        let tab = RepositoryTab(content: .repository(url: parent.dir, store: store, error: nil))
        workspace.adoptTabsForTesting([tab], active: tab.id)
        await store.reload()

        let sub = try XCTUnwrap(store.submodules.first)
        store.openSubmodule(at: sub.absolutePath)
        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertEqual(workspace.activeTab?.url?.lastPathComponent, "child")

        // Opening again focuses the existing tab instead of opening a duplicate.
        store.openSubmodule(at: sub.absolutePath)
        XCTAssertEqual(workspace.tabs.count, 2)

        await store.removeSubmodule(sub, force: false)
        XCTAssertEqual(workspace.tabs.map(\.id), [tab.id])
        XCTAssertTrue(store.submodules.isEmpty)
    }
}
